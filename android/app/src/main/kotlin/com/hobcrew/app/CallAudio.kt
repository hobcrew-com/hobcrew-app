package com.hobcrew.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.view.textclassifier.TextClassificationManager
import android.view.textclassifier.TextLanguage
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.log10
import kotlin.math.sqrt

/** Captures the same microphone stream before and after the caller cuts in. */
internal class CallAudio(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "hobcrew/call_audio")
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val pipeWriter = Executors.newSingleThreadExecutor()
    private val audio = activity.getSystemService(AudioManager::class.java)
    private var running: Reading? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var callTone: MediaPlayer? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "outputStatus" -> result.success(outputStatus())
                "identifySpeechLanguages" -> identifySpeechLanguages(call.arguments as? List<*>, result)
                "startCallTone" -> result.success(startCallTone(call.argument<String>("name")))
                "stopCallTone" -> {
                    stopCallTone()
                    result.success(null)
                }
                "read" -> {
                    val id = call.argument<Int>("id")
                    val text = call.argument<String>("text")
                    val locale = call.argument<String>("locale")
                    val speechLocale = call.argument<String>("speechLocale")
                    val pause = call.argument<Int>("pauseMs")
                    val captureInput = call.argument<Boolean>("captureInput") ?: true
                    if (id == null || text.isNullOrBlank() || locale == null || pause == null ||
                        running != null || !supported(captureInput)
                    ) {
                        result.success(false)
                    } else {
                        val run = Reading(id, text, locale, speechLocale, pause, captureInput, result)
                        running = run
                        run.prepare()
                    }
                }
                "setInputEnabled" -> {
                    val enabled = call.arguments as? Boolean
                    if (enabled != null) running?.setInputEnabled(enabled)
                    result.success(null)
                }
                "stop" -> {
                    running?.finish()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun identifySpeechLanguages(phrases: List<*>?, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29 || phrases == null) {
            result.success(null)
            return
        }
        worker.execute {
            val classifier = activity.getSystemService(TextClassificationManager::class.java)?.textClassifier
            val languages = phrases.map { value ->
                val phrase = value as? String
                if (phrase == null || classifier == null) return@map null
                runCatching {
                    val detected = classifier.detectLanguage(TextLanguage.Request.Builder(phrase.take(600)).build())
                    val locale = if (detected.localeHypothesisCount > 0) detected.getLocale(0) else null
                    locale?.takeIf { detected.getConfidenceScore(it) >= 0.75f }?.toLanguageTag()
                }.getOrNull()
            }
            main.post { result.success(languages) }
        }
    }

    private fun startCallTone(name: String?): Int? {
        val filename = when (name) {
            "dialing" -> "dialing.wav"
            "connected" -> "connected.wav"
            "hangup" -> "hangup.wav"
            else -> return null
        }
        stopCallTone()
        val player = MediaPlayer()
        callTone = player
        return try {
            val asset = FlutterInjector.instance().flutterLoader()
                .getLookupKeyForAsset("assets/audio/$filename")
            activity.assets.openFd(asset).use { player.setDataSource(it.fileDescriptor, it.startOffset, it.length) }
            player.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            player.prepare()
            player.setOnCompletionListener {
                if (callTone === it) stopCallTone()
            }
            player.start()
            player.duration
        } catch (_: Exception) {
            stopCallTone()
            null
        }
    }

    private fun stopCallTone() {
        callTone?.release()
        callTone = null
    }

    private fun outputStatus(): String = when {
        audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).isEmpty() -> "unavailable"
        isMuted(AudioManager.STREAM_MUSIC) -> "muted"
        else -> "ready"
    }

    private fun isMuted(stream: Int) =
        audio.isStreamMute(stream) || audio.getStreamVolume(stream) == 0

    private fun supported(captureInput: Boolean) =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            (!captureInput || (
                activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED &&
                    AcousticEchoCanceler.isAvailable() && SpeechRecognizer.isRecognitionAvailable(activity)
            ))

    fun close() {
        channel.setMethodCallHandler(null)
        stopCallTone()
        running?.finish()
        tts?.shutdown()
        tts = null
        worker.shutdown()
        pipeWriter.shutdown()
    }

    private inner class Reading(
        private val id: Int,
        private val text: String,
        private val locale: String,
        private val speechLocale: String?,
        private val pauseMs: Int,
        captureInput: Boolean,
        private val result: MethodChannel.Result,
    ) {
        private val utterance = "call-$id"
        private val mode = audio.mode
        private val previousDevice = if (Build.VERSION.SDK_INT >= 31) audio.communicationDevice else null
        private var changedDevice = false
        private var openedAudio = false
        @Volatile private var record: AudioRecord? = null
        private var captureReleased = false
        private var recognizer: SpeechRecognizer? = null
        private var pipe: Array<ParcelFileDescriptor>? = null
        private var interrupted = false
        private val segments = mutableListOf<String>()
        @Volatile private var closed = false
        private var inputEnabled = captureInput
        private var handled = true
        private var error = false
        private val initTimeout = Runnable { finish(handled = false) }
        private val resultTimeout = Runnable { finish() }
        private val playbackTimeout = Runnable { finish(error = !interrupted) }

        private val playbackMeter = TtsPlaybackMeter()
        private var playbackOrigin = 0L
        private val playbackTick = object : Runnable {
            override fun run() {
                if (closed || interrupted) return
                val elapsed = SystemClock.uptimeMillis() - playbackOrigin
                emit("playbackLevel", "value" to playbackMeter.at(elapsed))
                main.postDelayed(this, TtsPlaybackMeter.WINDOW_MS.toLong())
            }
        }

        fun prepare() {
            if (ttsReady) {
                play()
                return
            }
            main.postDelayed(initTimeout, 3000)
            if (tts != null) return
            tts = TextToSpeech(activity.applicationContext) { status ->
                main.post {
                    if (tts == null) return@post
                    ttsReady = status == TextToSpeech.SUCCESS
                    if (ttsReady) {
                        running?.play()
                    } else {
                        tts?.shutdown()
                        tts = null
                        running?.finish(handled = false)
                    }
                }
            }
        }

        @SuppressLint("MissingPermission")
        private fun play() {
            if (closed) return
            main.removeCallbacks(initTimeout)
            val player = tts
            if (Build.VERSION.SDK_INT < 33 || player == null ||
                !selectVoice(player) ||
                text.length > TextToSpeech.getMaxSpeechInputLength()
            ) {
                finish(handled = false)
                return
            }

            try {
                audio.mode = AudioManager.MODE_IN_COMMUNICATION
                openedAudio = true
                // Keep a connected headset. Use the speaker for a handset call.
                if (audio.communicationDevice?.type in setOf(null, AudioDeviceInfo.TYPE_BUILTIN_EARPIECE)) {
                    val speaker = audio.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }
                    if (speaker != null) changedDevice = audio.setCommunicationDevice(speaker)
                }
                // Use ordinary media playback when the call stream is muted.
                if (isMuted(AudioManager.STREAM_VOICE_CALL)) {
                    finish(handled = false)
                    return
                }
                player.setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                player.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onBeginSynthesis(id: String?, sampleRateInHz: Int, audioFormat: Int, channelCount: Int) {
                        if (id == utterance && !closed) {
                            playbackMeter.configure(sampleRateInHz, audioFormat, channelCount)
                        }
                    }

                    override fun onAudioAvailable(id: String?, audio: ByteArray) {
                        if (id == utterance && !closed) playbackMeter.addPcm(audio)
                    }

                    override fun onStart(id: String?) {
                        val started = SystemClock.uptimeMillis()
                        main.post {
                            if (id != utterance || closed || interrupted) return@post
                            if (playbackOrigin == 0L) playbackOrigin = started
                            main.post(playbackTick)
                        }
                    }

                    override fun onRangeStart(id: String?, start: Int, end: Int, frame: Int) {
                        val markersAt = SystemClock.uptimeMillis()
                        val offset = playbackMeter.timeOfFrame(frame) ?: return
                        main.post {
                            if (id == utterance && !closed && !interrupted) {
                                playbackOrigin = markersAt - offset
                            }
                        }
                    }

                    override fun onDone(utteranceId: String?) {
                        main.post { if (utteranceId == utterance && !interrupted) finish() }
                    }
                    @Deprecated("Required by Android")
                    override fun onError(utteranceId: String?) {
                        main.post { if (utteranceId == utterance && !interrupted) finish(error = true) }
                    }
                })
                if (inputEnabled && !startMicrophone()) {
                    finish(handled = false)
                    return
                }
            } catch (_: Exception) {
                finish(handled = false)
                return
            }

            if (player.speak(text, TextToSpeech.QUEUE_FLUSH, null, utterance) != TextToSpeech.SUCCESS) {
                finish(error = true)
                return
            }
            main.postDelayed(playbackTimeout, 120_000)
            emit("monitoring", "active" to (record != null))
        }

        private fun selectVoice(player: TextToSpeech): Boolean {
            if (speechLocale != null && player.setLanguage(Locale.forLanguageTag(speechLocale)) >= 0) {
                return true
            }
            return player.setLanguage(Locale.forLanguageTag(locale)) >= 0
        }

        @SuppressLint("MissingPermission")
        private fun startMicrophone(): Boolean {
            if (!supported(true)) return false
            var recorder: AudioRecord? = null
            var canceller: AcousticEchoCanceler? = null
            var endpoints: Array<ParcelFileDescriptor>? = null
            try {
                val format = AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build()
                val bufferSize = AudioRecord.getMinBufferSize(
                    SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
                )
                check(bufferSize > 0)
                val mic = AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
                    .setAudioFormat(format).setBufferSizeInBytes(maxOf(bufferSize, FRAME_BYTES * 8)).build()
                recorder = mic
                check(mic.state == AudioRecord.STATE_INITIALIZED)
                val echo = checkNotNull(AcousticEchoCanceler.create(mic.audioSessionId))
                canceller = echo
                check(echo.setEnabled(true) == 0 && echo.enabled)
                val audioPipe = ParcelFileDescriptor.createPipe()
                endpoints = audioPipe
                Os.fcntlInt(audioPipe[1].fileDescriptor, OsConstants.F_SETFL, OsConstants.O_NONBLOCK)
                mic.startRecording()
                check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                pipe = audioPipe
                record = mic
                captureReleased = false
                worker.execute { capture(mic, echo, audioPipe[1]) }
                return true
            } catch (_: Exception) {
                record = null
                pipe = null
                endpoints?.forEach { runCatching { it.close() } }
                canceller?.release()
                recorder?.release()
                return false
            }
        }

        // A previous capture can still be unwinding when the caller unmutes.
        private fun capturing(recorder: AudioRecord) = !closed && record === recorder

        private fun emit(event: String, data: Pair<String, Any>? = null) {
            val args = mutableMapOf<String, Any>("id" to id)
            if (data != null) args[data.first] = data.second
            channel.invokeMethod(event, args)
        }

        private fun capture(recorder: AudioRecord, echo: AcousticEchoCanceler, output: ParcelFileDescriptor) {
            val preRoll = ArrayDeque<ByteArray>()
            val pending = ArrayBlockingQueue<ByteArray>(300)
            val gate = SpeechGate(pauseMs)
            val frame = ByteArray(FRAME_BYTES)
            var peak = 0.0
            var measuredFrames = 0
            try {
                while (capturing(recorder)) {
                    var offset = 0
                    while (offset < frame.size && capturing(recorder)) {
                        val n = recorder.read(frame, offset, frame.size - offset)
                        if (n <= 0) {
                            main.post { if (capturing(recorder)) finish(error = !interrupted) }
                            return
                        }
                        offset += n
                    }
                    if (!capturing(recorder)) break
                    val hadSpeech = gate.started
                    val rms = level(frame)
                    val atEnd = gate.update(rms)
                    if (!hadSpeech) {
                        preRoll.addLast(frame.copyOf())
                        if (preRoll.size > 16) preRoll.removeFirst()
                        if (gate.started) {
                            main.post { if (capturing(recorder)) startRecognition() }
                            pending.addAll(preRoll)
                            preRoll.clear()
                            pipeWriter.execute { feedRecognizer(recorder, output, pending) }
                        }
                    } else {
                        check(pending.offer(frame.copyOf()))
                    }
                    if (gate.started) {
                        peak = maxOf(peak, rms)
                        if (!hadSpeech || ++measuredFrames >= 3) {
                            val dbfs = 20 * log10(maxOf(1.0, peak) / 32768.0)
                            val volume = ((dbfs + 52) / 37).coerceIn(0.0, 1.0)
                            main.post { if (capturing(recorder) && interrupted) emit("level", "value" to volume) }
                            peak = 0.0
                            measuredFrames = 0
                        }
                    }
                    if (atEnd) {
                        check(pending.offer(ByteArray(0)))
                        return
                    }
                }
            } catch (_: Exception) {
                main.post { if (capturing(recorder)) finish(error = !interrupted) }
            } finally {
                main.post {
                    echo.release()
                    recorder.release()
                    if (record === recorder) {
                        if (closed) settled() else captureReleased = true
                    }
                }
            }
        }

        // A slow recognition service must not block reads from the microphone.
        private fun feedRecognizer(
            recorder: AudioRecord, output: ParcelFileDescriptor, pending: ArrayBlockingQueue<ByteArray>,
        ) {
            try {
                while (capturing(recorder)) {
                    val frame = pending.poll(100, TimeUnit.MILLISECONDS) ?: continue
                    if (frame.isEmpty()) break
                    var offset = 0
                    var stalled = 0
                    while (capturing(recorder) && offset < frame.size) {
                        try {
                            offset += Os.write(output.fileDescriptor, frame, offset, frame.size - offset)
                            stalled = 0
                        } catch (error: ErrnoException) {
                            if (error.errno != OsConstants.EAGAIN || stalled++ >= 250) throw error
                            Thread.sleep(10)
                        }
                    }
                }
            } catch (_: Exception) {
                main.post { if (capturing(recorder)) finish() }
            } finally {
                runCatching { output.close() }
                main.post { if (capturing(recorder)) main.postDelayed(resultTimeout, 3500) }
            }
        }

        private fun startRecognition() {
            if (closed || !inputEnabled || Build.VERSION.SDK_INT < 33) return
            interrupted = true
            main.removeCallbacks(playbackTick)
            tts?.stop()
            emit("speech")
            try {
                val reader = SpeechRecognizer.createSpeechRecognizer(activity)
                recognizer = reader
                reader.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) = Unit
                    override fun onBeginningOfSpeech() = Unit
                    override fun onRmsChanged(rmsdB: Float) = Unit
                    override fun onBufferReceived(buffer: ByteArray?) = Unit
                    override fun onEndOfSpeech() = Unit
                    override fun onPartialResults(partialResults: Bundle?) {
                        words(partialResults)?.let { showPartial(it) }
                    }
                    override fun onEvent(eventType: Int, params: Bundle?) = Unit
                    override fun onError(error: Int) = finish()
                    override fun onSegmentResults(segmentResults: Bundle) {
                        if (!closed) words(segmentResults)?.let {
                            segments.add(it)
                            showPartial()
                        }
                    }
                    override fun onEndOfSegmentedSession() = sendWords(segments.joinToString(" "))
                    override fun onResults(results: Bundle?) =
                        sendWords(words(results) ?: segments.joinToString(" "))
                })
                reader.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, pipe?.get(0))
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                    .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, SAMPLE_RATE)
                    .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE))
            } catch (_: Exception) {
                finish()
            }
        }

        private fun words(result: Bundle?) =
            result?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()

        private fun showPartial(partial: String = "") {
            if (closed) return
            val preview = (segments + partial).joinToString(" ").trim()
            if (preview.isNotEmpty()) emit("partialWords", "text" to preview)
        }

        private fun sendWords(words: String) {
            if (closed) return
            val recognized = normalize(words)
            val spoken = normalize(text)
            val repeatsPlayback = recognized == spoken ||
                (recognized.count { it == ' ' } >= 2 && " $spoken ".contains(" $recognized "))
            if (recognized.isNotEmpty() && !repeatsPlayback) {
                emit("words", "text" to words)
            }
            finish()
        }

        fun setInputEnabled(enabled: Boolean) {
            if (closed || inputEnabled == enabled) return
            inputEnabled = enabled
            if (interrupted) {
                if (!enabled) finish()
                return
            }
            if (!openedAudio) return
            if (enabled) {
                emit("monitoring", "active" to startMicrophone())
            } else {
                val mic = record
                record = null
                mic?.let { runCatching { it.stop() } }
                pipe?.forEach { runCatching { it.close() } }
                pipe = null
                emit("monitoring", "active" to false)
            }
        }

        fun finish(handled: Boolean = true, error: Boolean = false) {
            if (closed) return
            closed = true
            this.handled = handled
            this.error = error
            main.removeCallbacks(initTimeout)
            main.removeCallbacks(resultTimeout)
            main.removeCallbacks(playbackTimeout)
            main.removeCallbacks(playbackTick)
            tts?.stop()
            recognizer?.destroy()
            pipe?.forEach { runCatching { it.close() } }
            val mic = record
            if (mic == null || captureReleased) {
                settled()
            } else {
                runCatching { mic.stop() }
            }
        }

        private fun settled() {
            if (running !== this) return
            running = null
            if (openedAudio) {
                if (Build.VERSION.SDK_INT >= 31 && changedDevice) {
                    audio.clearCommunicationDevice()
                    if (mode == AudioManager.MODE_IN_COMMUNICATION && previousDevice != null) {
                        audio.setCommunicationDevice(previousDevice)
                    }
                }
                audio.mode = mode
            }
            if (error) result.error("playback", null, null) else result.success(handled)
        }
    }

    companion object {
        private const val SAMPLE_RATE = 16000
        private const val FRAME_BYTES = SAMPLE_RATE / 50 * 2
        private val separators = Regex("[^\\p{L}\\p{N}]+")

        private fun normalize(text: String) = text.lowercase(Locale.ROOT).replace(separators, " ").trim()

        private fun level(frame: ByteArray): Double {
            var squares = 0.0
            for (i in frame.indices step 2) {
                val sample = ((frame[i + 1].toInt() shl 8) or (frame[i].toInt() and 255)).toDouble()
                squares += sample * sample
            }
            return sqrt(squares / (frame.size / 2))
        }
    }
}

/** Frames are 20 ms. Learn background level only outside detected speech. */
internal class SpeechGate(private val pauseMs: Int) {
    private var noise = 120.0
    private var onsetFrames = 0
    private var silenceFrames = 0
    private var spokenFrames = 0
    var started = false
        private set

    fun update(rms: Double): Boolean {
        val voiced = rms >= maxOf(410.0, noise * 3.2)
        if (!voiced && !started) noise = noise * 0.95 + rms * 0.05
        if (!started) {
            onsetFrames = if (voiced) onsetFrames + 1 else 0
            started = onsetFrames >= 4
        } else {
            spokenFrames++
            silenceFrames = if (voiced) 0 else silenceFrames + 1
        }
        return started && (silenceFrames * 20 >= pauseMs || spokenFrames >= 2250)
    }
}
