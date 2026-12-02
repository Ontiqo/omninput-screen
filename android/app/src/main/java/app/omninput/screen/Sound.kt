// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTimestamp
import android.media.AudioTrack
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.floor

/**
 * Playing the cast's sound in step with every other screen, the way multi-room speakers do it (the same as Omninput's
 * native/cast/src/playout.rs and the Apple TV app): each 10 ms frame is due at a time on this TV's clock, the player
 * knows when the next sample it writes reaches the speaker, and the difference is taken out by playing a touch faster
 * or slower (at most 0.2%, inaudible), never with gaps. Only a large error (the start, a gap in the network) is fixed
 * at once.
 */
class Playout {
    private var started = false
    private var err = 0.0
    private var rate = 0.0
    private var frac = 0.0
    private var prevL = 0f
    private var prevR = 0f
    /** Frames in a row whose error was beyond RESYNC_US (a single odd reading of the device's position is ignored). */
    private var far = 0
    /** An error still being eased out (microseconds; positive: late, so frames are shortened). */
    private var ease = 0L

    class Out(val silence: Int, val samples: ShortArray)

    /** One frame (interleaved stereo) due at [atUs] (0: as soon as possible), when the next sample would reach the speaker at [landsUs]; null: leave it out. */
    fun frame(pcm: ShortArray, atUs: Long, landsUs: Long): Out? {
        if (atUs == 0L) { started = true; return Out(0, resample(pcm, 1.0)) }
        val e = landsUs - atUs
        far = if (started && abs(e) > RESYNC_US) far + 1 else 0
        // Playing: a lasting error is eased out (each frame cross-faded with itself shifted, up to 5 ms a frame),
        // never a gap or a jump.
        if (started && far >= 5) { far = 0; ease += e }
        if (started && ease != 0L) {
            val step = ease.coerceIn(-5_000L, 5_000L)
            ease -= step
            err = 0.0
            val s = minOf((abs(step) * 48 / 1000).toInt(), pcm.size / 2 - 1)
            prevL = pcm[pcm.size - 2].toFloat(); prevR = pcm[pcm.size - 1].toFloat()
            return Out(0, if (step > 0) shorten(pcm, s) else lengthen(pcm, s))
        }
        if (!started) {
            far = 0
            if (e > 0) return null
            started = true; err = 0.0; rate = 0.0; frac = 0.0
            prevL = pcm[pcm.size - 2].toFloat(); prevR = pcm[pcm.size - 1].toFloat()
            return Out((-e * 48_000 / 1_000_000).toInt(), pcm)
        }
        err += (e.coerceIn(-RESYNC_US, RESYNC_US) - err) * 0.1
        val s = err / 1e6
        // The lasting part (the clocks' difference) builds up only while the speed isn't at its limit: building up
        // while it is would carry the correction on past zero (an overshoot of a few milliseconds).
        if (abs(rate + s / CORRECT_S) < MAX_SKEW) rate = (rate + s * 0.01 / CORRECT_S).coerceIn(-MAX_SKEW, MAX_SKEW)
        return Out(0, resample(pcm, 1 + (rate + s / CORRECT_S).coerceIn(-MAX_SKEW, MAX_SKEW)))
    }

    private fun shorten(pcm: ShortArray, s: Int): ShortArray {
        val n = pcm.size / 2; val m = n - s
        val out = ShortArray(m * 2)
        for (i in 0 until m) {
            val w = i.toFloat() / maxOf(m, 1)
            for (c in 0..1) out[i * 2 + c] = (pcm[i * 2 + c] * (1 - w) + pcm[(i + s) * 2 + c] * w).toInt().toShort()
        }
        return out
    }

    private fun lengthen(pcm: ShortArray, s: Int): ShortArray {
        val n = pcm.size / 2
        val out = ShortArray((n + s) * 2)
        for (i in 0 until n + s) for (c in 0..1) {
            out[i * 2 + c] = when {
                i < s -> pcm[i * 2 + c]
                i < n -> { val w = (i - s).toFloat() / maxOf(n - s, 1); (pcm[i * 2 + c] * (1 - w) + pcm[(i - s) * 2 + c] * w).toInt().toShort() }
                else -> pcm[(i - s) * 2 + c]
            }
        }
        return out
    }

    private fun resample(pcm: ShortArray, speed: Double): ShortArray {
        val n = pcm.size / 2
        val out = ShortArray(pcm.size + 8)
        var k = 0
        var pos = frac - 1
        while (pos < n - 1 && k + 1 < out.size) {
            val i = floor(pos).toInt()
            val t = (pos - i).toFloat()
            for (c in 0..1) {
                val a = if (i < 0) (if (c == 0) prevL else prevR) else pcm[i * 2 + c].toFloat()
                val b = pcm[(i + 1) * 2 + c].toFloat()
                out[k++] = (a + (b - a) * t).toInt().coerceIn(-32768, 32767).toShort()
            }
            pos += speed
        }
        frac = pos - (n - 1)
        prevL = pcm[pcm.size - 2].toFloat(); prevR = pcm[pcm.size - 1].toFloat()
        return out.copyOf(k)
    }

    companion object {
        const val RESYNC_US = 15_000L
        const val MAX_SKEW = 0.002
        const val CORRECT_S = 2.0
    }
}

/** The cast's sound (odp L4 PCM: 16-bit, 48 kHz stereo, 10 ms a frame) on this TV's output, in step ([Playout]). */
class Sound {
    private class Frame(val pcm: ByteArray, val playAtUs: Long)

    private val frames = ArrayBlockingQueue<Frame>(100)
    private val track: AudioTrack
    private val playout = Playout()
    private val stamp = AudioTimestamp()
    /** Samples written to the track so far. */
    private var written = 0L
    @Volatile private var running = true

    init {
        val format = AudioFormat.Builder().setSampleRate(48_000).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
        val min = AudioTrack.getMinBufferSize(48_000, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
        track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
            .setAudioFormat(format)
            .setBufferSizeInBytes(maxOf(min, 1920 * 8))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        track.play()
        Thread({ play() }, "sound").start()
    }

    fun push(pcm: ByteArray, playAtUs: Long) {
        frames.offer(Frame(pcm, playAtUs))
    }

    /** When the next sample written reaches the speaker, on this TV's clock (microseconds since 1970). */
    private fun lands(): Long {
        val now = System.currentTimeMillis() * 1000
        // The frame that reached the output, and when (Android's own timing of the output, HDMI included).
        if (track.getTimestamp(stamp)) {
            val at = now - (System.nanoTime() - stamp.nanoTime) / 1000
            return at + maxOf(0L, written - stamp.framePosition) * 1_000_000 / 48_000
        }
        return now + maxOf(0L, written - (track.playbackHeadPosition.toLong() and 0xFFFFFFFFL)) * 1_000_000 / 48_000
    }

    private fun play() {
        while (running) {
            val f = try { frames.poll(200, TimeUnit.MILLISECONDS) } catch (e: InterruptedException) { break } ?: continue
            val pcm = ShortArray(f.pcm.size / 2) { i -> ((f.pcm[i * 2].toInt() and 0xFF) or (f.pcm[i * 2 + 1].toInt() shl 8)).toShort() }
            val out = playout.frame(pcm, f.playAtUs, lands()) ?: continue
            if (out.silence > 0) {
                track.write(ShortArray(out.silence * 2), 0, out.silence * 2)
                written += out.silence
            }
            track.write(out.samples, 0, out.samples.size)
            written += out.samples.size / 2
        }
    }

    fun stop() {
        running = false
        try { track.stop() } catch (_: Exception) {}
        track.release()
    }
}
