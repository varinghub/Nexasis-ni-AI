package com.varinghub.nexasisni

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.ContentResolver
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import androidx.exifinterface.media.ExifInterface
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.min

class MainActivity : FlutterActivity(), RecognitionListener {
    companion object {
        private const val CHANNEL = "com.localaiassistant.local_ai_assistant/platform"
        private const val REQUEST_DOCUMENT = 4101
        private const val REQUEST_GALLERY = 4102
        private const val REQUEST_CAMERA = 4103
        private const val REQUEST_CAMERA_PERMISSION = 4201
        private const val REQUEST_AUDIO_PERMISSION = 4202
        private const val SPEECH_RESTART_DELAY_MS = 250L
        private const val COMPLETE_SILENCE_MS = 8_000L
        private const val POSSIBLY_COMPLETE_SILENCE_MS = 6_000L
        private const val MINIMUM_SPEECH_LENGTH_MS = 60_000L
    }

    private lateinit var channel: MethodChannel
    private var pendingPickerResult: MethodChannel.Result? = null
    private var pendingCameraAfterPermission = false
    private var cameraOutputFile: File? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var recognitionActive = false
    private var userStoppedRecognition = false
    private var speechLocale: String? = null
    private var committedSpeech = ""
    private var currentSpeech = ""
    private val mainHandler = Handler(Looper.getMainLooper())
    private var textToSpeech: TextToSpeech? = null
    private var ttsReady = false
    private val pdfExecutor = Executors.newSingleThreadExecutor()

    override fun provideFlutterEngine(context: Context): FlutterEngine = ChatRuntime.engine(context)
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onResume() {
        super.onResume()
        // Re-attach the process-owned Flutter engine after split-screen,
        // picture-in-picture or background recreation so the cached surface
        // is connected to the visible Activity again.
        ChatRuntime.attach(this)
        ChatRuntime.updateScreen()
    }

    override fun onPostResume() {
        super.onPostResume()
        ChatRuntime.attach(this)
        window.decorView.post { window.decorView.invalidate() }
    }
    fun ensureNotificationPermission() {
        val preferences = getSharedPreferences("notification_permission", MODE_PRIVATE)
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && !preferences.getBoolean("asked", false)) {
            preferences.edit().putBoolean("asked", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4203)
        }
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = ChatRuntime.attach(this)
        initialiseTextToSpeech()
    }

    fun handleUiCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStoragePath" -> result.success(filesDir.absolutePath)
            "pickDocument" -> launchDocumentPicker(result)
            "pickGalleryImage" -> launchGalleryPicker(result)
            "captureImage" -> captureImage(result)
            "startListening" -> startListening(call.argument<String>("locale"), result)
            "stopListening" -> {
                stopListening()
                result.success(null)
            }
            "speak" -> speak(call.argument<String>("text").orEmpty(), result)
            "stopSpeaking" -> {
                textToSpeech?.stop()
                channel.invokeMethod("ttsState", false)
                result.success(null)
            }
            "shareText" -> shareText(call.argument<String>("text").orEmpty(), result)
            "optimizeImage" -> optimizeImage(
                call.argument<String>("path").orEmpty(),
                call.argument<Int>("maxDimension") ?: 1600,
                call.argument<Int>("quality") ?: 82,
                result,
            )
            "renderPdf" -> renderPdf(
                call.argument<String>("path").orEmpty(),
                call.argument<Int>("maxPages") ?: 20,
                result,
            )
            else -> result.notImplemented()
        }
    }

    private fun launchDocumentPicker(result: MethodChannel.Result) {
        if (!claimPicker(result)) return
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"

        }
        startActivityForResult(intent, REQUEST_DOCUMENT)
    }

    private fun launchGalleryPicker(result: MethodChannel.Result) {
        if (!claimPicker(result)) return
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
        }
        startActivityForResult(intent, REQUEST_GALLERY)
    }

    private fun captureImage(result: MethodChannel.Result) {
        if (!claimPicker(result)) return
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            pendingCameraAfterPermission = true
            requestPermissions(arrayOf(Manifest.permission.CAMERA), REQUEST_CAMERA_PERMISSION)
            return
        }
        launchCamera()
    }

    private fun claimPicker(result: MethodChannel.Result): Boolean {
        if (pendingPickerResult != null) {
            result.error("PICKER_BUSY", "Another attachment picker is already open.", null)
            return false
        }
        pendingPickerResult = result
        return true
    }

    private fun launchCamera() {
        try {
            val folder = File(filesDir, "attachments").apply { mkdirs() }
            val file = File(folder, "camera_${System.currentTimeMillis()}.jpg")
            cameraOutputFile = file
            val outputUri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                putExtra(MediaStore.EXTRA_OUTPUT, outputUri)
                addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            if (intent.resolveActivity(packageManager) == null) {
                finishPickerError("CAMERA_UNAVAILABLE", "No camera application is available.")
                return
            }
            startActivityForResult(intent, REQUEST_CAMERA)
        } catch (error: Exception) {
            finishPickerError("CAMERA_FAILED", error.message ?: "Unable to open the camera.")
        }
    }

    @Deprecated("Uses the compatibility activity result bridge required by FlutterActivity.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if(requestCode == LocalModelManager.PICK_MODEL) { ChatRuntime.pickedModel(resultCode,data); return }
        if (requestCode !in listOf(REQUEST_DOCUMENT, REQUEST_GALLERY, REQUEST_CAMERA)) return
        if (resultCode != Activity.RESULT_OK) {
            pendingPickerResult?.success(null)
            pendingPickerResult = null
            return
        }
        try {
            val picked = if (requestCode == REQUEST_CAMERA) {
                val file = cameraOutputFile
                    ?: throw IllegalStateException("Camera output is missing.")
                pickedFileMap(file, "image/jpeg")
            } else {
                val uri = data?.data
                    ?: throw IllegalStateException("Selected file URI is missing.")
                copyContentUri(uri)
            }
            pendingPickerResult?.success(picked)
        } catch (error: Exception) {
            finishPickerError(
                "ATTACHMENT_READ_FAILED",
                error.message ?: "Unable to read the selected file.",
            )
            return
        }
        pendingPickerResult = null
    }

    private fun copyContentUri(uri: Uri): Map<String, Any> {
        val originalName = queryDisplayName(uri)
            ?: "attachment_${System.currentTimeMillis()}"
        val safeName = originalName.replace(Regex("[^A-Za-z0-9._ -]"), "_").take(120)
        val folder = File(filesDir, "attachments").apply { mkdirs() }
        val destination = File(folder, "${System.currentTimeMillis()}_$safeName")
        try {
            contentResolver.openInputStream(uri).use { input ->
                requireNotNull(input) { "Unable to open selected file." }
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        require(total <= 25L * 1024 * 1024) { "Attachment exceeds 25 MB. Select a smaller file." }
                        output.write(buffer, 0, count)
                    }
                }
            }
        } catch (error: Exception) { destination.delete(); throw error }
        val mime = contentResolver.getType(uri) ?: mimeFromName(originalName)
        return pickedFileMap(destination, mime, originalName)
    }

    private fun queryDisplayName(uri: Uri): String? {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return uri.lastPathSegment
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        ).use { cursor ->
            if (cursor != null && cursor.moveToFirst()) return cursor.getString(0)
        }
        return null
    }

    private fun pickedFileMap(
        file: File,
        mimeType: String,
        displayName: String = file.name,
    ): Map<String, Any> = mapOf(
        "path" to file.absolutePath,
        "name" to displayName,
        "mimeType" to mimeType,
        "sizeBytes" to file.length(),
    )

    private fun mimeFromName(name: String): String {
        return when (name.substringAfterLast('.', "").lowercase()) {
            "pdf" -> "application/pdf"
            "json" -> "application/json"
            "xml" -> "application/xml"
            "csv" -> "text/csv"
            "md", "markdown" -> "text/markdown"
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            else -> "text/plain"
        }
    }

    private fun finishPickerError(code: String, message: String) {
        pendingPickerResult?.error(code, message, null)
        pendingPickerResult = null
    }

    private fun startListening(locale: String?, result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_AUDIO_PERMISSION)
            result.success(null)
            return
        }
        startSpeechInternal(locale, resetTranscript = true)
        result.success(null)
    }

    private fun startSpeechInternal(
        locale: String? = speechLocale,
        resetTranscript: Boolean = false,
    ) {
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(this)) {
            channel.invokeMethod(
                "speechError",
                "Offline speech recognition is unavailable. Install an on-device language pack or type your message.",
            )
            return
        }
        if (speechRecognizer == null) {
            speechRecognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(this).also {
                it.setRecognitionListener(this)
            }
        }
        if (resetTranscript) {
            committedSpeech = ""
            currentSpeech = ""
            speechLocale = locale
        }
        userStoppedRecognition = false
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS,
                COMPLETE_SILENCE_MS,
            )
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS,
                POSSIBLY_COMPLETE_SILENCE_MS,
            )
            putExtra(
                RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS,
                MINIMUM_SPEECH_LENGTH_MS,
            )
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE,
                locale ?: Locale.getDefault().toLanguageTag(),
            )
        }
        speechRecognizer?.startListening(intent)
        recognitionActive = true
    }

    private fun stopListening() {
        userStoppedRecognition = true
        recognitionActive = false
        mainHandler.removeCallbacksAndMessages(null)
        val finalText = combinedSpeech(currentSpeech)
        if (finalText.isNotBlank()) channel.invokeMethod("speechFinal", finalText)
        speechRecognizer?.cancel()
    }

    override fun onResults(results: Bundle?) {
        recognitionActive = false
        val text = results
            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.firstOrNull()
            .orEmpty()
        if (text.isNotBlank()) committedSpeech = combinedSpeech(text)
        currentSpeech = ""
        if (userStoppedRecognition) {
            if (committedSpeech.isNotBlank()) {
                channel.invokeMethod("speechFinal", committedSpeech)
            }
        } else {
            if (committedSpeech.isNotBlank()) {
                channel.invokeMethod("speechPartial", committedSpeech)
            }
            restartSpeechRecognition()
        }
    }

    override fun onPartialResults(partialResults: Bundle?) {
        val text = partialResults
            ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
            ?.firstOrNull()
            .orEmpty()
        if (text.isNotBlank()) {
            currentSpeech = text
            channel.invokeMethod("speechPartial", combinedSpeech(text))
        }
    }

    override fun onError(error: Int) {
        recognitionActive = false
        if (userStoppedRecognition && error in listOf(
                SpeechRecognizer.ERROR_CLIENT,
                SpeechRecognizer.ERROR_NO_MATCH,
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
            )
        ) return
        if (!userStoppedRecognition && error in listOf(
                SpeechRecognizer.ERROR_CLIENT,
                SpeechRecognizer.ERROR_NO_MATCH,
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
            )
        ) {
            restartSpeechRecognition()
            return
        }
        val message = when (error) {
            SpeechRecognizer.ERROR_AUDIO -> "Audio recording failed."
            SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                "Microphone permission was denied."
            SpeechRecognizer.ERROR_NETWORK,
            SpeechRecognizer.ERROR_NETWORK_TIMEOUT ->
                "The device speech recognition service reported a network error."
            SpeechRecognizer.ERROR_NO_MATCH ->
                "No speech was recognised. Please try again."
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
                "Speech recognizer is busy. Please wait and retry."
            SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech was detected."
            else -> "Speech recognition failed (code $error)."
        }
        channel.invokeMethod("speechError", message)
    }

    private fun combinedSpeech(segment: String): String =
        listOf(committedSpeech.trim(), segment.trim())
            .filter { it.isNotEmpty() }
            .joinToString(" ")

    private fun restartSpeechRecognition() {
        mainHandler.postDelayed(
            {
                if (!userStoppedRecognition && !isFinishing && !isDestroyed) {
                    startSpeechInternal(resetTranscript = false)
                }
            },
            SPEECH_RESTART_DELAY_MS,
        )
    }

    override fun onReadyForSpeech(params: Bundle?) = Unit
    override fun onBeginningOfSpeech() = Unit
    override fun onRmsChanged(rmsdB: Float) = Unit
    override fun onBufferReceived(buffer: ByteArray?) = Unit
    override fun onEndOfSpeech() { recognitionActive = false }
    override fun onEvent(eventType: Int, params: Bundle?) = Unit

    private fun initialiseTextToSpeech() {
        textToSpeech = TextToSpeech(this) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                textToSpeech?.language = Locale.getDefault()
                textToSpeech?.setSpeechRate(0.92f)
                textToSpeech?.setOnUtteranceProgressListener(
                    object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {
                            runOnUiThread { channel.invokeMethod("ttsState", true) }
                        }

                        override fun onDone(utteranceId: String?) {
                            runOnUiThread { channel.invokeMethod("ttsState", false) }
                        }

                        @Deprecated("Android TTS callback")
                        override fun onError(utteranceId: String?) {
                            runOnUiThread { channel.invokeMethod("ttsState", false) }
                        }
                    },
                )
            }
        }
    }

    private fun speak(text: String, result: MethodChannel.Result) {
        if (!ttsReady) {
            result.error(
                "TTS_NOT_READY",
                "Text-to-speech is not ready on this device.",
                null,
            )
            return
        }
        if (text.isBlank()) {
            result.error("TTS_EMPTY", "There is no answer to read aloud.", null)
            return
        }
        val offlineVoice = textToSpeech?.voices?.firstOrNull { !it.isNetworkConnectionRequired && it.locale.language == Locale.getDefault().language }
        if(offlineVoice == null) { result.error("OFFLINE_TTS_UNAVAILABLE", "Install an offline TTS voice for your device language.", null); return }
        textToSpeech?.voice = offlineVoice
        textToSpeech?.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "local_ai_answer",
        )
        result.success(null)
    }

    private fun shareText(text: String, result: MethodChannel.Result) {
        if (text.isBlank()) {
            result.error("SHARE_EMPTY", "There is no answer to share.", null)
            return
        }
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        startActivity(Intent.createChooser(intent, "Share answer"))
        result.success(null)
    }

    private fun optimizeImage(
        path: String,
        maxDimension: Int,
        quality: Int,
        result: MethodChannel.Result,
    ) {
        pdfExecutor.execute {
            var source: Bitmap? = null
            var oriented: Bitmap? = null
            var scaled: Bitmap? = null
            var optimizedFile: File? = null
            try {
                val file = File(path)
                require(file.exists() && file.length() > 0) {
                    "The image is empty or unavailable."
                }
                source = android.graphics.BitmapFactory.decodeFile(file.absolutePath)
                requireNotNull(source) { "Unable to decode the selected image." }

                val orientation = try {
                    ExifInterface(file.absolutePath).getAttributeInt(
                        ExifInterface.TAG_ORIENTATION,
                        ExifInterface.ORIENTATION_NORMAL,
                    )
                } catch (_: Exception) {
                    ExifInterface.ORIENTATION_NORMAL
                }

                val matrix = android.graphics.Matrix()
                when (orientation) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                    ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                    ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
                    ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
                    ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
                    ExifInterface.ORIENTATION_TRANSPOSE -> {
                        matrix.setRotate(90f)
                        matrix.postScale(-1f, 1f)
                    }
                    ExifInterface.ORIENTATION_TRANSVERSE -> {
                        matrix.setRotate(270f)
                        matrix.postScale(-1f, 1f)
                    }
                }

                oriented = if (!matrix.isIdentity) {
                    Bitmap.createBitmap(
                        source!!,
                        0,
                        0,
                        source!!.width,
                        source!!.height,
                        matrix,
                        true,
                    )
                } else {
                    source
                }

                val longest = maxOf(oriented!!.width, oriented!!.height)
                val scale = if (longest > maxDimension) {
                    maxDimension.toDouble() / longest.toDouble()
                } else {
                    1.0
                }
                scaled = if (scale < 1.0) {
                    Bitmap.createScaledBitmap(
                        oriented!!,
                        (oriented!!.width * scale).toInt().coerceAtLeast(1),
                        (oriented!!.height * scale).toInt().coerceAtLeast(1),
                        true,
                    )
                } else {
                    oriented
                }

                val folder = File(cacheDir, "optimized_attachments").apply { mkdirs() }
                optimizedFile = File(
                    folder,
                    "optimized_${System.currentTimeMillis()}_${Thread.currentThread().id}.jpg",
                )
                FileOutputStream(optimizedFile).use { output ->
                    require(
                        scaled!!.compress(
                            Bitmap.CompressFormat.JPEG,
                            quality.coerceIn(60, 95),
                            output,
                        ),
                    ) { "Unable to encode optimized image." }
                }
                val bytes = optimizedFile.readBytes()
                require(bytes.isNotEmpty()) { "Unable to read optimized image." }
                val width = scaled!!.width
                val height = scaled!!.height
                optimizedFile.delete()
                optimizedFile = null

                runOnUiThread {
                    result.success(
                        mapOf(
                            "base64" to Base64.encodeToString(bytes, Base64.NO_WRAP),
                            "width" to width,
                            "height" to height,
                            "sizeBytes" to bytes.size,
                        ),
                    )
                }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(
                        "IMAGE_OPTIMIZATION_FAILED",
                        error.message ?: "Unable to optimize the selected image.",
                        null,
                    )
                }
            } finally {
                optimizedFile?.delete()
                if (scaled != null && scaled !== oriented && scaled !== source) {
                    scaled?.recycle()
                }
                if (oriented != null && oriented !== source) oriented?.recycle()
                source?.recycle()
            }
        }
    }

    private fun renderPdf(path: String, maxPages: Int, result: MethodChannel.Result) {
        pdfExecutor.execute {
            try {
                val file = File(path)
                require(file.exists() && file.length() > 0) {
                    "The PDF file is empty or unavailable."
                }
                ParcelFileDescriptor.open(
                    file,
                    ParcelFileDescriptor.MODE_READ_ONLY,
                ).use { descriptor ->
                    PdfRenderer(descriptor).use { renderer ->
                        val totalPages = renderer.pageCount
                        if (totalPages == 0) {
                            throw IllegalArgumentException("The PDF contains no pages.")
                        }
                        if (totalPages > maxPages) {
                            runOnUiThread {
                                result.error(
                                    "PDF_TOO_LARGE",
                                    "PDF contains $totalPages pages. The safety limit is $maxPages; no pages were processed.",
                                    mapOf(
                                        "totalPages" to totalPages,
                                        "processedPages" to 0,
                                    ),
                                )
                            }
                            return@execute
                        }

                        val images = ArrayList<String>(totalPages)
                        for (index in 0 until totalPages) {
                            renderer.openPage(index).use { page ->
                                val scale = min(2.0, 1600.0 / page.width.toDouble())
                                val width = (page.width * scale).toInt().coerceAtLeast(1)
                                val height = (page.height * scale).toInt().coerceAtLeast(1)
                                val bitmap = Bitmap.createBitmap(
                                    width,
                                    height,
                                    Bitmap.Config.ARGB_8888,
                                )
                                Canvas(bitmap).drawColor(Color.WHITE)
                                page.render(
                                    bitmap,
                                    null,
                                    null,
                                    PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY,
                                )
                                val bytes = ByteArrayOutputStream()
                                bitmap.compress(Bitmap.CompressFormat.JPEG, 86, bytes)
                                images.add(
                                    Base64.encodeToString(
                                        bytes.toByteArray(),
                                        Base64.NO_WRAP,
                                    ),
                                )
                                bitmap.recycle()
                            }
                        }
                        runOnUiThread {
                            result.success(
                                mapOf(
                                    "totalPages" to totalPages,
                                    "processedPages" to images.size,
                                    "images" to images,
                                ),
                            )
                        }
                    }
                }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error(
                        "PDF_RENDER_FAILED",
                        error.message ?: "The PDF could not be rendered.",
                        null,
                    )
                }
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQUEST_CAMERA_PERMISSION -> {
                if (granted && pendingCameraAfterPermission) {
                    pendingCameraAfterPermission = false
                    launchCamera()
                } else {
                    pendingCameraAfterPermission = false
                    finishPickerError("PERMISSION_DENIED", "Camera permission was denied.")
                }
            }
            REQUEST_AUDIO_PERMISSION -> {
                if (granted) startSpeechInternal(resetTranscript = true)
                else channel.invokeMethod(
                    "speechError",
                    "Microphone permission was denied.",
                )
            }
        }
    }

    override fun onDestroy() {
        userStoppedRecognition = true
        mainHandler.removeCallbacksAndMessages(null)
        speechRecognizer?.destroy()
        speechRecognizer = null
        textToSpeech?.stop()
        textToSpeech?.shutdown()
        pdfExecutor.shutdownNow()
        if (isFinishing) channel.invokeMethod("hostClosed", null)
        ChatRuntime.detach(this)
        super.onDestroy()
    }
}
