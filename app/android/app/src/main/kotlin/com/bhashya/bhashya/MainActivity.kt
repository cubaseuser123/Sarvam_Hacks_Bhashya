package com.bhashya.bhashya

import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bhashya/sound")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "chime" -> chime()
                        "load" -> load(call.arguments as String)
                        "resume" -> player?.let {
                            ended = false
                            it.start()
                        }
                        "pause" -> player?.pause()
                        "seek" -> player?.let {
                            ended = false
                            it.seekTo(call.arguments as Int)
                        }
                        "stop" -> stop()
                        "state" -> return@setMethodCallHandler result.success(
                            player?.let {
                                mapOf("at" to it.currentPosition, "length" to it.duration, "playing" to it.isPlaying, "done" to ended)
                            },
                        )
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("sound", error.message, null)
                }
            }
    }

    /** The spoken summary being played, if any. */
    private var player: MediaPlayer? = null
    private var ended = false

    private fun load(path: String) {
        stop()
        player = MediaPlayer().apply {
            setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            setDataSource(path)
            setOnCompletionListener { ended = true }
            prepare()
            start()
        }
    }

    private fun stop() {
        player?.release()
        player = null
        ended = false
    }

    override fun onDestroy() {
        stop()
        super.onDestroy()
    }

    private fun chime() {
        // The call's own volume and output, so it is as loud as the voice that follows.
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val session = getSystemService(AudioManager::class.java).generateAudioSessionId()
        MediaPlayer.create(this, R.raw.chime, attributes, session)?.apply {
            setOnCompletionListener { it.release() }
            start()
        }
    }
}
