package com.varinghub.nexasisagent
import android.os.Build
import android.os.StatFs
import android.os.Environment
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
class MainActivity : FlutterActivity() {
 override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
  super.configureFlutterEngine(flutterEngine)
  MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexasis/agent").setMethodCallHandler { call, result ->
   try {
    when(call.method) {
     "deviceInfo" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}\nAndroid ${Build.VERSION.RELEASE}\nAPI ${Build.VERSION.SDK_INT}")
     "storageInfo" -> { val s=StatFs(Environment.getDataDirectory().path); result.success("Data partition total: ${s.totalBytes / 1073741824.0} GiB\nAvailable: ${s.availableBytes / 1073741824.0} GiB") }
     else -> result.notImplemented()
    }
   } catch(e: Exception) { result.error("DEVICE_ERROR",e.message,null) }
  }
 }
}
