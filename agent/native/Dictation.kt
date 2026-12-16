package com.varinghub.nexasisagent

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodChannel

internal class Dictation(private val activity: Activity) {
    private var result: MethodChannel.Result? = null
    private var engine: SpeechRecognizer? = null
    private val handler = Handler(Looper.getMainLooper())
    private val timeout = Runnable { finish(error = "Voice input timed out. Tap the mic to retry.") }

    fun request(reply: MethodChannel.Result) {
        if (result != null) return reply.error("VOICE", "Already listening", null)
        result = reply
        try {
            if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
                finish(error = "On-device speech unavailable. Enable Android offline speech recognition or use your keyboard mic.")
            } else if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                start()
            } else {
                activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 5103)
            }
        } catch (e: Exception) { finish(error = e.message ?: "Microphone unavailable") }
    }

    fun start() {
        if (result == null) return
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED)
            return finish(error = "Allow microphone access in Android settings to dictate.")
        try {
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            engine = recognizer
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onResults(results: Bundle?) {
                    if (engine !== recognizer) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    if (text.isNullOrBlank()) finish(error = "No speech detected.") else finish(text)
                }
                override fun onError(error: Int) {
                    if (engine !== recognizer) return
                    finish(error = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech detected. Try again."
                        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE, SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "Install an offline speech pack for your device language."
                        else -> "Offline voice input failed ($error). Check microphone access and offline speech packs."
                    })
                }
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            handler.postDelayed(timeout, 45000)
            recognizer.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            })
        } catch (e: Exception) { finish(error = e.message ?: "Microphone unavailable") }
    }

    fun finish(text: String? = null, error: String? = null) {
        handler.removeCallbacks(timeout)
        val old = engine
        engine = null
        old?.destroy()
        val reply = result ?: return
        result = null
        if (error != null) reply.error("VOICE", error, null) else reply.success(text)
    }
}
