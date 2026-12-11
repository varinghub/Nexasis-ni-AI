package com.varinghub.nexasisni

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/** Process-owned engine and workers. Activity detach must not cancel a user job. */
interface GenerationBackend {
    val activeRequest: String?
    fun started(id: String)
    fun failedStart(id: String, reason: String)
    fun cancel(id: String)
}

object ChatRuntime : GenerationBackend {
    private const val CHANNEL = "com.localaiassistant.local_ai_assistant/platform"
    private lateinit var app: Context
    private var cachedEngine: FlutterEngine? = null
    private lateinit var channel: MethodChannel
    private var host = WeakReference<MainActivity>(null)
    private val main = Handler(Looper.getMainLooper())
    private val extractionWorker = Executors.newSingleThreadExecutor()
    private var startResult: MethodChannel.Result? = null
    override var activeRequest: String? = null
        private set
    private lateinit var models: LocalModelManager

    fun engine(context: Context): FlutterEngine {
        cachedEngine?.let { return it }
        app = context.applicationContext
        val engine = FlutterEngine(app)
        cachedEngine = engine
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        models = LocalModelManager(app, { host.get() }) { update ->
            if (update["requestId"] == activeRequest) {
                GenerationService.current?.progress(activeRequest!!, update["tokens"] as? Int ?: 0, update["phase"] as? String ?: "generating")
            }
            channel.invokeMethod("localGenerationProgress", update)
        }
        channel.setMethodCallHandler(::handle)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return engine
    }

    fun attach(activity: MainActivity): MethodChannel {
        host = WeakReference(activity)
        updateScreen()
        return channel
    }
    fun detach(activity: MainActivity) {
        if (host.get() === activity) host.clear()
    }
    fun updateScreen() {
        host.get()?.window?.let {
            if (activeRequest != null) it.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else it.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
    fun pickedModel(code: Int, data: Intent?) = models.picked(code, data)

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (models.handle(call, result)) return
        when (call.method) {
            "getStoragePath" -> result.success(app.filesDir.absolutePath)
            "beginBackgroundTask" -> {
                val id = call.argument<String>("requestId")
                if (id.isNullOrEmpty() || activeRequest != null) {
                    result.error("BUSY", "Another background request is active.", null)
                    return
                }
                val activity = host.get()
                if (activity == null || activity.isFinishing || activity.isDestroyed) {
                    result.error("APP_NOT_VISIBLE", "Open the app before starting a new request.", null)
                    return
                }
                activity.ensureNotificationPermission()
                activeRequest = id
                startResult = result
                updateScreen()
                try {
                    app.startForegroundService(Intent(app, GenerationService::class.java).putExtra("requestId", id))
                } catch (error: Exception) { failedStart(id, error.message ?: "Background generation could not start.") }
            }
            "endBackgroundTask" -> {
                finish(call.argument<String>("requestId").orEmpty())
                result.success(null)
            }
            "extractAttachmentText" -> {
                val path = call.argument<String>("path").orEmpty()
                val pdf = call.argument<Boolean>("pdf") ?: false
                extractionWorker.execute {
                    try {
                        val extracted = OfflineTextExtractor(app).extract(path, pdf)
                        main.post { result.success(extracted) }
                    } catch (error: Exception) {
                        main.post { result.error("EXTRACTION_FAILED", error.message ?: "Attachment could not be read.", null) }
                    } catch (error: OutOfMemoryError) {
                        main.post { result.error("EXTRACTION_MEMORY", "Not enough memory for OCR. Select a smaller image/PDF.", null) }
                    }
                }
            }
            "extractDocumentText" -> {
                val path = call.argument<String>("path").orEmpty()
                val format = call.argument<String>("format").orEmpty()
                extractionWorker.execute {
                    try {
                        val text = OfflineDocument(app).read(path, format)
                        main.post { result.success(text) }
                    } catch (error: Exception) {
                        main.post { result.error("DOCUMENT_READ_FAILED", error.message ?: "Could not read this document.", null) }
                    } catch (_: OutOfMemoryError) {
                        main.post { result.error("DOCUMENT_MEMORY", "This document is too large to process on the device.", null) }
                    }
                }
            }
            else -> host.get()?.handleUiCall(call, result)
                ?: result.error("APP_NOT_VISIBLE", "This action requires the app screen to be open.", null)
        }
    }
    override fun started(id: String) {
        if (activeRequest != id) return
        startResult?.success(null)
        startResult = null
    }
    override fun failedStart(id: String, reason: String) {
        if (activeRequest != id) return
        startResult?.error("BACKGROUND_START_FAILED", reason, null)
        startResult = null
        finish(id)
    }
    override fun cancel(id: String) {
        if (activeRequest != id) return
        try { LocalLlamaBridge.nativeCancel() } catch (_: Throwable) { }
        channel.invokeMethod("backgroundCancel", id)
        finish(id)
    }
    fun finish(id: String) {
        if (activeRequest != id) return
        // Resolve startup if Cancel wins the start-service race.
        startResult?.error("CANCELLED", "Request cancelled before generation started.", null)
        startResult = null
        activeRequest = null
        updateScreen()
        GenerationService.current?.finish(id)
    }
}
