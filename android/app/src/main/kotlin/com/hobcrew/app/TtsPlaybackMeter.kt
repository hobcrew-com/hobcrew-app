package com.hobcrew.app

import android.media.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.sqrt

/** Short RMS windows from TTS PCM, indexed by time in the spoken utterance. */
internal class TtsPlaybackMeter {
    private val levels = ArrayList<Double>()
    private var sampleRate = 0
    private var samplesPerWindow = 0
    private var encoding = 0
    private var samples = 0
    private var squares = 0.0

    @Synchronized
    fun configure(rate: Int, format: Int, channels: Int) {
        sampleRate = rate
        samplesPerWindow = rate * channels * WINDOW_MS / 1000
        encoding = format
        levels.clear()
        samples = 0
        squares = 0.0
    }

    @Synchronized
    fun addPcm(audio: ByteArray) {
        if (samplesPerWindow <= 0) return
        val pcm = ByteBuffer.wrap(audio).order(ByteOrder.LITTLE_ENDIAN)
        val bytesPerSample = when (encoding) {
            AudioFormat.ENCODING_PCM_8BIT -> 1
            AudioFormat.ENCODING_PCM_16BIT -> 2
            AudioFormat.ENCODING_PCM_FLOAT -> 4
            else -> return
        }
        while (pcm.remaining() >= bytesPerSample) {
            val value = when (bytesPerSample) {
                1 -> ((pcm.get().toInt() and 255) - 128) / 128.0
                2 -> pcm.short / 32768.0
                else -> pcm.float.toDouble().takeIf(Double::isFinite) ?: 0.0
            }
            squares += value * value
            if (++samples == samplesPerWindow) {
                levels.add(normalized(squares, samples))
                squares = 0.0
                samples = 0
            }
        }
    }

    @Synchronized
    fun timeOfFrame(frame: Int): Long? =
        if (sampleRate > 0) frame.toLong() * 1000 / sampleRate else null

    @Synchronized
    fun at(elapsedMs: Long): Double {
        val window = (elapsedMs.coerceAtLeast(0) / WINDOW_MS).toInt()
        return levels.getOrNull(window) ?: if (window == levels.size && samples > 0) {
            normalized(squares, samples)
        } else 0.0
    }

    private fun normalized(squares: Double, count: Int): Double {
        val dbfs = 20 * log10(sqrt(squares / count).coerceAtLeast(0.00001))
        return ((dbfs + 46) / 34).coerceIn(0.0, 1.0)
    }

    companion object {
        const val WINDOW_MS = 40
    }
}
