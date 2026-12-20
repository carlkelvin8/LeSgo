package com.lesgo.app

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.roundToInt

/** Applies about +6 dB with a soft knee to the PCM WAV produced by Android TTS. */
internal fun boostLeslyWave(file: File) {
    RandomAccessFile(file, "rw").use { wav ->
        val header = ByteArray(44)
        wav.readFully(header)
        val format = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        require(String(header, 0, 4, Charsets.US_ASCII) == "RIFF")
        require(String(header, 8, 8, Charsets.US_ASCII) == "WAVEfmt ")
        require(format.getInt(16) == 16 && format.getShort(20).toInt() == 1)
        require(String(header, 36, 4, Charsets.US_ASCII) == "data")
        val bits = format.getShort(34).toInt()
        require(bits == 8 || bits == 16)
        val stride = bits / 8
        val size = format.getInt(40)
        require(size > 0 && size % stride == 0 && size.toLong() <= wav.length() - header.size)

        val bytes = ByteArray(8192)
        val pcm = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        var remaining = size
        while (remaining > 0) {
            val count = minOf(remaining, bytes.size)
            val position = wav.filePointer
            wav.readFully(bytes, 0, count)
            for (offset in 0 until count step stride) {
                if (bits == 16) {
                    pcm.putShort(offset, boostSample(pcm.getShort(offset).toInt(), 32767).toShort())
                } else {
                    val centered = (bytes[offset].toInt() and 0xff) - 128
                    bytes[offset] = (boostSample(centered, 127) + 128).toByte()
                }
            }
            wav.seek(position)
            wav.write(bytes, 0, count)
            remaining -= count
        }
    }
}

private fun boostSample(sample: Int, max: Int): Int {
    val scaled = abs(sample) * 2.0
    val knee = max * 0.8
    val headroom = max - knee
    val excess = scaled - knee
    val limited = if (excess <= 0) scaled else knee + headroom * excess / (headroom + excess)
    return limited.roundToInt() * if (sample < 0) -1 else 1
}
