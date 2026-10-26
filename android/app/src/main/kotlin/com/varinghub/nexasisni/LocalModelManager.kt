package com.varinghub.nexasisni
import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.util.UUID
import java.util.concurrent.Executors

class LocalModelManager(private val context: Context, private val activityProvider: () -> Activity?, private val onProgress: (Map<String, Any?>) -> Unit) {
 private val worker=Executors.newSingleThreadExecutor()
 private val main=Handler(Looper.getMainLooper())
 private val folder get()=File(context.filesDir,"models").apply { mkdirs() }
 private var picker: MethodChannel.Result?=null
 private val preferences=context.getSharedPreferences("local_model_state", Activity.MODE_PRIVATE)
 private var loaded: String?=null
 private var busy=false
 private var destroyed=false
 companion object { const val PICK_MODEL=5101 }
 private fun info(f: File)=mapOf("name" to f.name,"sizeBytes" to f.length(),"loaded" to (loaded==f.name))
 private fun resolve(name: String): File {
  require(name==File(name).name && name.endsWith(".gguf",true)) { "Invalid model filename." }; return File(folder,name)
 }
 private fun job(result: MethodChannel.Result, block: () -> Any?) {
  if(busy) { result.error("BUSY","Wait for the model operation to finish.",null); return }; busy=true
  worker.execute {
   try { val value=block(); main.post { busy=false; if(!destroyed) result.success(value) } }
   catch(e: Throwable) { main.post { busy=false; if(!destroyed) result.error("LOCAL_MODEL_ERROR",if(e is OutOfMemoryError) "Low memory. Close other apps and reload the model." else e.message ?: "Local model operation failed.",null) } }
  }
 }
 fun handle(call: MethodCall,result: MethodChannel.Result): Boolean {
  when(call.method) {
   "listLocalModels" -> result.success(folder.listFiles()?.filter { it.extension.lowercase()=="gguf" }?.map(::info) ?: emptyList<Any>())
   "importLocalModel" -> {
    if(busy || picker!=null) { result.error("BUSY","Another model operation is active.",null); return true }
    picker=result
    try { val activity=activityProvider() ?: error("Open the app to import a model."); activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply { type="*/*"; addCategory(Intent.CATEGORY_OPENABLE) },PICK_MODEL) }
    catch(e: Exception) { picker=null; result.error("PICKER_ERROR",e.message,null) }
   }
   "loadLocalModel", "restoreLocalModel" -> job(result) {
    val restoring=call.method=="restoreLocalModel"
    if(restoring && preferences.getBoolean("restore_in_progress",false)) {
     preferences.edit().putBoolean("restore_in_progress",false).remove("last_model").commit()
     error("Previous model restore was interrupted. Choose a smaller model and load it manually.")
    }
    val name=if(restoring) preferences.getString("last_model",null) else call.argument<String>("name")
    if(name==null) return@job null
    val f=resolve(name); require(f.isFile) { "Model file missing. Import it again." }
    LocalLlamaBridge.nativeUnload(); loaded=null
    val memory=ActivityManager.MemoryInfo(); (context.getSystemService(Activity.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
    require(!memory.lowMemory && memory.availMem > 512L*1024*1024) {
     "Android reports low available memory (${memory.availMem / (1024*1024)} MB). Close other apps before loading a model."
    }
    preferences.edit().putBoolean("restore_in_progress",true).commit()
    try {
     loaded=null; LocalLlamaBridge.nativeLoadModel(f.absolutePath,Runtime.getRuntime().availableProcessors().coerceIn(1,4)); loaded=f.name
     preferences.edit().putString("last_model",f.name).putBoolean("restore_in_progress",false).commit()
     info(f)
    } catch(error: Throwable) {
     preferences.edit().putBoolean("restore_in_progress",false).remove("last_model").commit()
     throw error
    }
   }
   "generateLocal" -> {
    if(busy) { result.error("BUSY","Generation is still finishing.",null); return true }
    try { LocalLlamaBridge.nativeResetCancel() } catch(e: Throwable) { result.error("NATIVE_LOAD",e.message,null); return true }
    job(result) {
     require(loaded!=null) { "Model not loaded. Open Model Library and load a GGUF." }
     val messages=call.argument<List<Map<String,String>>>("messages") ?: emptyList()
     val requestId=call.argument<String>("requestId")
     val progress=object: LocalGenerationCallback {
      override fun onProgress(text: ByteArray,tokens: Int,phase: String) {
       val snapshot=String(text,Charsets.UTF_8)
       main.post { if(!destroyed) onProgress(mapOf("requestId" to requestId,"text" to snapshot,"tokens" to tokens,"phase" to phase)) }
      }
     }
     String(LocalLlamaBridge.nativeGenerate(messages.map { it["role"] ?: "user" }.toTypedArray(),messages.map { it["content"].orEmpty() }.toTypedArray(),call.argument<Int>("maxTokens") ?: 256,(call.argument<Double>("temperature") ?: 0.7).toFloat(),progress),Charsets.UTF_8)
    }
   }
   "cancelLocalGeneration" -> { if(loaded!=null) LocalLlamaBridge.nativeCancel(); result.success(null) }
   "unloadLocalModel" -> job(result) { preferences.edit().remove("last_model").commit(); if(loaded!=null) LocalLlamaBridge.nativeUnload(); loaded=null; null }
   "deleteLocalModel" -> job(result) { val f=resolve(call.argument<String>("name").orEmpty()); if(preferences.getString("last_model",null)==f.name) preferences.edit().remove("last_model").commit(); if(loaded==f.name) { LocalLlamaBridge.nativeUnload(); loaded=null }; require(f.delete()) { "Could not delete model." }; null }
   else -> return false
  }; return true
 }
 fun picked(code: Int,data: Intent?) {
  val result=picker ?: return; picker=null; val uri=data?.data
  if(code!=Activity.RESULT_OK || uri==null) { result.success(null); return }; job(result) { importFile(uri) }
 }
 private fun importFile(uri: Uri): Any {
  var name="model.gguf"; var expected=-1L
  context.contentResolver.query(uri,null,null,null,null)?.use { c -> if(c.moveToFirst()) {
   val ni=c.getColumnIndex(OpenableColumns.DISPLAY_NAME); if(ni>=0) name=c.getString(ni)
   val si=c.getColumnIndex(OpenableColumns.SIZE); if(si>=0 && !c.isNull(si)) expected=c.getLong(si)
  } }
  require(name.endsWith(".gguf",true)) { "Select a .gguf model file." }
  require(expected<0 || expected+64L*1024*1024<folder.usableSpace) { "Not enough storage to import model." }
  val tmp=File(folder,"${UUID.randomUUID()}.part")
  try {
   context.contentResolver.openInputStream(uri).use { input ->
    requireNotNull(input) { "Cannot open selected file." }
    tmp.outputStream().use { out ->
     val buffer=ByteArray(1024*1024); var total=0L
     while(true) { val n=input.read(buffer); if(n<0) break; require(folder.usableSpace>n+32L*1024*1024) { "Not enough free storage." }; out.write(buffer,0,n); total+=n }
     require(expected<0 || total==expected) { "Incomplete model copy. Import again." }
    }
   }
   RandomAccessFile(tmp,"r").use { f ->
    require(f.length()>=24) { "Invalid GGUF: file too short." }; val magic=ByteArray(4); f.readFully(magic)
    require(String(magic,Charsets.US_ASCII)=="GGUF") { "Invalid GGUF header." }
    require(Integer.reverseBytes(f.readInt()) in 2..3) { "Unsupported GGUF version." }
    require(java.lang.Long.reverseBytes(f.readLong())>0) { "Invalid GGUF: no tensors." }
   }
   val safe=name.replace(Regex("[^A-Za-z0-9._-]"),"_").take(140).removeSuffix(".gguf")
   var dest=File(folder,"$safe.gguf"); if(dest.exists()) dest=File(folder,"${safe}_${System.currentTimeMillis()}.gguf")
   require(tmp.renameTo(dest)) { "Could not save model." }; return info(dest)
  } finally { tmp.delete() }
 }
 fun close() { destroyed=true; if(loaded!=null) LocalLlamaBridge.nativeCancel(); worker.execute { if(loaded!=null) LocalLlamaBridge.nativeUnload() }; worker.shutdown() }
}
