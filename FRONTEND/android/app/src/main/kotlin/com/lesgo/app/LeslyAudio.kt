package com.lesgo.app

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale
import java.util.concurrent.Executors

internal class LeslyAudio(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val channel = MethodChannel(messenger, "com.lesgo.app/lesly_audio")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var engine: TextToSpeech? = null
    private var ready = false
    private var released = false
    private var current: Reply? = null

    private class Reply(
        val id: Int,
        val text: String,
        val locale: String?,
        val voice: String?,
        val rate: Double?,
        val pitch: Double?,
        val result: MethodChannel.Result,
    ) {
        val utteranceId = id.toString()
        var file: File? = null
        var player: MediaPlayer? = null
        var timeout: Runnable? = null
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    val id = call.argument<Int>("id")
                    val text = call.argument<String>("text")
                    if (id == null || text.isNullOrBlank() || text.length > TextToSpeech.getMaxSpeechInputLength()) {
                        result.error("invalid_speech", null, null)
                    } else {
                        cancel()
                        val reply = Reply(
                            id, text, call.argument("locale"), call.argument("voice"),
                            call.argument("rate"), call.argument("pitch"), result,
                        )
                        current = reply
                        val timeout = Runnable { fail(reply, "speech_timeout") }
                        reply.timeout = timeout
                        main.postDelayed(timeout, 20_000L)
                        try {
                            if (engine == null) initialize() else if (ready) synthesize(reply)
                        } catch (_: RuntimeException) {
                            fail(reply, "speech_engine")
                        }
                    }
                }
                "stop" -> {
                    if (current?.id == call.arguments) cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun initialize() {
        engine = TextToSpeech(app) { status ->
            main.post {
                if (released) return@post
                val tts = engine ?: return@post
                if (status != TextToSpeech.SUCCESS ||
                    tts.setOnUtteranceProgressListener(progress) != TextToSpeech.SUCCESS
                ) {
                    tts.shutdown()
                    engine = null
                    current?.let { fail(it, "speech_engine") }
                    return@post
                }
                ready = true
                current?.let(::synthesize)
            }
        }
    }

    private fun synthesize(reply: Reply) {
        val tts = engine ?: return fail(reply, "speech_engine")
        try {
            reply.locale?.let { tts.setLanguage(Locale.forLanguageTag(it)) }
            val voice = reply.voice?.let { name -> tts.voices?.firstOrNull { it.name == name } }
            if (voice != null) tts.setVoice(voice)
            reply.rate?.let { tts.setSpeechRate(it.toFloat()) }
            reply.pitch?.let { tts.setPitch(it.toFloat()) }
            val file = File.createTempFile("lesly-", ".wav", app.cacheDir)
            reply.file = file
            if (tts.synthesizeToFile(reply.text, Bundle(), file, reply.utteranceId) != TextToSpeech.SUCCESS) {
                fail(reply, "speech_synthesis")
            }
        } catch (_: Exception) {
            fail(reply, "speech_synthesis")
        }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String) = Unit

        override fun onDone(utteranceId: String) {
            main.post {
                val reply = current?.takeIf { it.utteranceId == utteranceId } ?: return@post
                val file = reply.file ?: return@post fail(reply, "speech_file")
                worker.execute {
                    val boosted = runCatching { boostLeslyWave(file) }.isSuccess
                    main.post {
                        if (current === reply) {
                            if (boosted) play(reply, file) else fail(reply, "speech_format")
                        }
                    }
                }
            }
        }

        @Deprecated("Required by UtteranceProgressListener")
        override fun onError(utteranceId: String) = synthesisFailed(utteranceId)

        override fun onError(utteranceId: String, errorCode: Int) = synthesisFailed(utteranceId)

        override fun onStop(utteranceId: String, interrupted: Boolean) = synthesisFailed(utteranceId)

        private fun synthesisFailed(utteranceId: String) {
            main.post {
                current?.takeIf { it.utteranceId == utteranceId }?.let { fail(it, "speech_synthesis") }
            }
        }
    }

    private fun play(reply: Reply, file: File) {
        try {
            val player = MediaPlayer()
            reply.player = player
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            file.inputStream().use { player.setDataSource(it.fd) }
            // MediaPlayer holds the file descriptor. Keep speech out of shared storage.
            file.delete()
            player.setOnPreparedListener {
                if (current === reply) {
                    try {
                        player.start()
                        reply.timeout?.let(main::removeCallbacks)
                    } catch (_: RuntimeException) {
                        fail(reply, "speech_playback")
                    }
                }
            }
            player.setOnCompletionListener { if (current === reply) finish(reply, played = true) }
            player.setOnErrorListener { _, _, _ ->
                fail(reply, "speech_playback")
                true
            }
            player.prepareAsync()
        } catch (_: Exception) {
            fail(reply, "speech_playback")
        }
    }

    private fun fail(reply: Reply, code: String) {
        if (current !== reply) return
        finish(reply, played = false, error = code)
        if (ready) engine?.stop()
    }

    private fun cancel() {
        current?.let {
            finish(it, played = false)
            if (ready) engine?.stop()
        }
    }

    private fun finish(reply: Reply, played: Boolean, error: String? = null) {
        current = null
        reply.timeout?.let(main::removeCallbacks)
        reply.player?.release()
        reply.file?.delete()
        if (error == null) reply.result.success(played) else reply.result.error(error, null, null)
    }

    fun release() {
        released = true
        channel.setMethodCallHandler(null)
        cancel()
        engine?.shutdown()
        engine = null
        worker.shutdownNow()
    }
}
