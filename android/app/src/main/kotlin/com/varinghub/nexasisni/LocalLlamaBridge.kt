package com.varinghub.nexasisni
interface LocalGenerationCallback {
 fun onProgress(text: ByteArray, tokens: Int, phase: String)
}
object LocalLlamaBridge {
 init { System.loadLibrary("nexasisni_jni") }
 external fun nativeLoadModel(path: String, threads: Int)
 external fun nativeGenerate(roles: Array<String>, contents: Array<String>, maxTokens: Int, temperature: Float, progress: LocalGenerationCallback? = null): ByteArray
 external fun nativeCancel()
 external fun nativeResetCancel()
 external fun nativeUnload()
}
