package com.varinghub.nexasisni
interface LocalGenerationCallback {
 fun onProgress(text: ByteArray, tokens: Int, phase: String)
}
object LocalLlamaBridge {
 init { System.loadLibrary("nexasisni_jni") }
 external fun nativeLoadModel(path: String, threads: Int, context: Int)
 external fun nativeLoadPercent(): Int
 external fun nativeLoadProjector(path: String, threads: Int): Int
 external fun nativeGenerate(roles: Array<String>, contents: Array<String>, maxTokens: Int, temperature: Float, progress: LocalGenerationCallback? = null): ByteArray
 external fun nativeGenerateMedia(roles: Array<String>, contents: Array<String>, maxTokens: Int, temperature: Float, progress: LocalGenerationCallback, paths: Array<String>, kinds: Array<String>): ByteArray
 external fun nativeIsCancelled(): Boolean
 external fun nativeCancel()
 external fun nativeResetCancel()
 external fun nativeUnload()
}
