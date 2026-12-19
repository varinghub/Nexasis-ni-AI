package com.varinghub.nexasisagent

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.StatFs
import android.provider.OpenableColumns
import android.provider.Settings
import com.varinghub.nexasisni.LocalModelManager
import com.varinghub.nexasisni.OfflineDocument
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private lateinit var models: LocalModelManager
    private var transfer: MethodChannel.Result? = null
    private var payload: String? = null
    private var pending: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    private val voice = Dictation(this)
    private var closed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexasis/agent")
        models = LocalModelManager(applicationContext, { this }, importLimit = 4L * 1024 * 1024 * 1024) {
            if (!closed) channel.invokeMethod("progress", it)
        }
        val prefs = getSharedPreferences("journal", MODE_PRIVATE)
        channel.setMethodCallHandler { call, result ->
            try {
                if (!models.handle(call, result)) when (call.method) {
                    "snapshot" -> result.success(snapshot())
                    "export", "import" -> {
                        check(transfer == null)
                        val export = call.method == "export"
                        val picker = Intent(if(export) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply {
                            type = "application/json"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            putExtra(Intent.EXTRA_LOCAL_ONLY,true)
                            if(export) putExtra(Intent.EXTRA_TITLE,"Nexasis-backup.json")
                        }
                        val body = call.arguments as? String
                        require(!export || (body != null && body.toByteArray().size <= 16777216)) { "Backup exceeds 16 MiB." }
                        startActivityForResult(picker, if(export) 5110 else 5111)
                        transfer = result
                        payload = body
                    }
                    "read" -> result.success(prefs.getString("state", null))
                    "write" -> {
                        val state = call.arguments as String
                        io.execute {
                            val saved = prefs.edit().putString("state", state).commit()
                            runOnUiThread {
                                if (!closed) {
                                    if (saved) result.success(null)
                                    else result.error("SAVE", "Cannot save history", null)
                                }
                            }
                        }
                    }
                    "launch", "openApp", "alarm", "timer" -> result.success(deviceTool(call))
                    "uptime" -> {
                        val seconds = android.os.SystemClock.elapsedRealtime() / 1000
                        result.success("Time since boot: ${seconds / 3600}h ${seconds / 60 % 60}m ${seconds % 60}s")
                    }
                    "saver" -> {
                        val active = getSystemService(android.os.PowerManager::class.java)!!.isPowerSaveMode
                        result.success("Battery saver: ${if (active) "on" else "off"}")
                    }
                    "volume" -> {
                        val audio = getSystemService(android.media.AudioManager::class.java)!!
                        val stream = android.media.AudioManager.STREAM_MUSIC
                        val max = audio.getStreamMaxVolume(stream)
                        val level = audio.getStreamVolume(stream)
                        check(max > 0 && level in 0..max) { "Media volume unavailable" }
                        result.success("Media volume: $level/$max")
                    }
                    "battery" -> result.success(Diagnostics(this).battery())
                    "ram" -> result.success(Diagnostics(this).memory())
                    "thermal" -> result.success(Diagnostics(this).thermal())
                    "device" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
                    "storage" -> {
                        val disk = StatFs(filesDir.path)
                        result.success("Storage: %.1f GiB available of %.1f GiB".format(disk.availableBytes / 1073741824.0, disk.totalBytes / 1073741824.0))
                    }
                    "wifi", "bluetooth", "display", "sound", "location" -> {
                        val action = when (call.method) {
                            "wifi" -> Settings.ACTION_WIFI_SETTINGS
                            "bluetooth" -> Settings.ACTION_BLUETOOTH_SETTINGS
                            "display" -> Settings.ACTION_DISPLAY_SETTINGS
                            "sound" -> Settings.ACTION_SOUND_SETTINGS
                            else -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
                        }
                        try {
                            startActivity(Intent(action))
                            result.success("Settings requested. Confirm changes in Android.")
                        } catch (e: android.content.ActivityNotFoundException) {
                            result.error("UNAVAILABLE", "This settings page is unavailable.", null)
                        }
                    }
                    "dictate" -> voice.request(result)
                    "stopVoice" -> { voice.finish(); result.success(null) }
                    "attach" -> {
                        check(pending == null)
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        }, 5102)
                        pending = result
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("DEVICE", e.message, null) }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            5110, 5111 -> {
                val reply = transfer ?: return
                val body = payload
                transfer = null
                payload = null
                val uri = data?.data
                if(resultCode != Activity.RESULT_OK || uri == null) return reply.success(null)
                io.execute {
                    try {
                        val value = if(requestCode == 5110) {
                            requireNotNull(contentResolver.openOutputStream(uri,"wt")).use { it.write(requireNotNull(body).toByteArray()) }
                            "Saved"
                        } else {
                            requireNotNull(contentResolver.openInputStream(uri)).bufferedReader().use { reader ->
                                val text = StringBuilder()
                                val buffer = CharArray(8192)
                                while(true) {
                                    val n = reader.read(buffer)
                                    if(n < 0) break
                                    require(text.length+n <= 16777216) { "Backup too large" }
                                    text.append(buffer,0,n)
                                }
                                text.toString()
                            }
                        }
                        runOnUiThread { if(!closed) reply.success(value) }
                    } catch(e: Exception) {
                        runOnUiThread { if(!closed) reply.error("BACKUP",e.message,null) }
                    }
                }
            }
            LocalModelManager.PICK_MODEL -> models.picked(resultCode, data)
            5102 -> {
                val result = pending ?: return
                pending = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) return result.success(null)
                io.execute {
                    try {
                        val mime = contentResolver.getType(uri).orEmpty().substringBefore('/')
                        val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                            if (it.moveToFirst()) it.getString(0) else null
                        }.orEmpty()
                        val ext = name.substringAfterLast('.').lowercase()
                        val kind = if (mime in listOf("image","video","audio")) mime else ext
                        require(kind in listOf("image","audio","video","txt","md","csv","pdf","docx","pptx","xlsx","ods","odp","odt")) { "Unsupported file type" }
                        val dir = File(cacheDir, "attachments").apply { mkdirs() }
                        val file = File.createTempFile("input", ".bin", dir)
                        val value = try {
                            requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                                file.outputStream().use { output ->
                                    val buffer = ByteArray(65536)
                                    var total = 0L
                                    while (true) {
                                        val n = input.read(buffer)
                                        if (n < 0) break
                                        total += n
                                        require(total <= 25L*1024*1024) { "File exceeds 25 MiB" }
                                        output.write(buffer, 0, n)
                                    }
                                    require(total > 0)
                                }
                            }
                            if (kind in listOf("image","video","audio","pdf")) {
                                mapOf("mediaPath" to file.path, "mediaKind" to kind)
                            } else {
                                val text = if (kind in listOf("txt","md","csv")) file.bufferedReader().use {
                                    val chars = CharArray(3000)
                                    String(chars, 0, it.read(chars).coerceAtLeast(0))
                                } else OfflineDocument(applicationContext).read(file.path, kind)
                                file.delete()
                                mapOf("text" to text.take(3000))
                            }
                        } catch (e: Exception) { file.delete(); throw e }
                        runOnUiThread { if (!closed) result.success(value + ("name" to name.ifBlank { kind })) else file.delete() }
                    } catch (e: Exception) {
                        runOnUiThread { if (!closed) result.error("FILE", e.message, null) }
                    }
                }
            }
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == 5103) voice.start()
        else super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onStop() {
        voice.finish()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        voice.finish()
        closed = true
        models.close()
        io.shutdown()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
