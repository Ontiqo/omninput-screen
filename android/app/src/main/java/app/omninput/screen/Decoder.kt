// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.media.MediaCodec
import android.media.MediaFormat
import android.view.Surface
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/** H.264 or HEVC frames (`mime`) to the screen with the device's decoder, each shown at its time on the shared clock. */
class Decoder(private val surface: Surface, w: Int, h: Int, mime: String, private val failed: () -> Unit, private val measured: (Long) -> Unit, private val sized: (Int, Int) -> Unit) {
    private class Frame(val data: ByteArray, val showAtUs: Long, val capturedUs: Long, val key: Boolean)

    private val frames = ArrayBlockingQueue<Frame>(30)
    private val codec: MediaCodec = MediaCodec.createDecoderByType(mime)
    @Volatile private var running = true
    private val feeder: Thread
    /** Presentation time → capture time, for the delay report. */
    private val captured = java.util.concurrent.ConcurrentHashMap<Long, Long>()
    private val delays = ArrayList<Long>()
    private var reported = System.nanoTime()
    private var lastPts = 0L

    init {
        val format = MediaFormat.createVideoFormat(mime, w.coerceAtLeast(320), h.coerceAtLeast(240))
        // The host may change size mid-session: room up to 4K without a new decoder.
        format.setInteger(MediaFormat.KEY_MAX_WIDTH, 3840)
        format.setInteger(MediaFormat.KEY_MAX_HEIGHT, 2160)
        if (android.os.Build.VERSION.SDK_INT >= 30) format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        codec.configure(format, surface, null, 0)
        codec.start()
        feeder = Thread({ feed() }, "decode-in").apply { start() }
        Thread({ drain() }, "decode-out").start()
    }

    /** Hands a frame over (from the receiver's thread); an old one goes if the decoder falls behind. */
    fun push(data: ByteArray, showAtUs: Long, capturedUs: Long, key: Boolean) {
        if (!frames.offer(Frame(data, showAtUs, capturedUs, key))) {
            frames.clear()
            failed() // the next frame to decode must be a key frame
        }
    }

    private fun feed() {
        while (running) {
            // stop() interrupts this wait.
            val f = try { frames.poll(200, TimeUnit.MILLISECONDS) } catch (e: InterruptedException) { break } ?: continue
            try {
                val index = codec.dequeueInputBuffer(100_000)
                if (index < 0) { failed(); continue }
                val buf = codec.getInputBuffer(index) ?: continue
                buf.clear()
                buf.put(f.data)
                // Presentation times must rise: the show time, or now while the clock is still being measured.
                var pts = if (f.showAtUs > 0) f.showAtUs else System.currentTimeMillis() * 1000
                if (pts <= lastPts) pts = lastPts + 1
                lastPts = pts
                if (f.capturedUs > 0) captured[pts] = f.capturedUs
                codec.queueInputBuffer(index, 0, f.data.size, pts, if (f.key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
            } catch (e: Exception) {
                if (running) failed()
            }
        }
    }

    private fun drain() {
        val info = MediaCodec.BufferInfo()
        while (running) {
            val index = try { codec.dequeueOutputBuffer(info, 100_000) } catch (e: Exception) { break }
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                // The picture's real size (the visible part, without the encoder's padding).
                val f = codec.outputFormat
                val w = if (f.containsKey("crop-right")) f.getInteger("crop-right") - f.getInteger("crop-left") + 1 else f.getInteger(MediaFormat.KEY_WIDTH)
                val h = if (f.containsKey("crop-bottom")) f.getInteger("crop-bottom") - f.getInteger("crop-top") + 1 else f.getInteger(MediaFormat.KEY_HEIGHT)
                sized(w, h)
                continue
            }
            if (index < 0) continue
            val nowUs = System.currentTimeMillis() * 1000
            val showAt = info.presentationTimeUs
            // On the shared clock: hand the frame to the display for its moment (late ones show at once).
            val at = System.nanoTime() + (showAt - nowUs).coerceIn(0, 1_000_000) * 1000
            try { codec.releaseOutputBuffer(index, at) } catch (e: Exception) { break }
            captured.remove(showAt)?.let { c ->
                // Capture to decoded (the group's target is added on top, as on the other screens).
                delays.add(nowUs - c)
                if (delays.size > 300) delays.subList(0, delays.size - 150).clear()
            }
            // Every 5 s, the median delay from capture to picture (odp sync.latency).
            if (System.nanoTime() - reported > 5_000_000_000 && delays.size >= 10) {
                measured(delays.sorted()[delays.size / 2])
                reported = System.nanoTime()
            }
            captured.keys.removeIf { it < showAt - 5_000_000 }
        }
    }

    fun stop() {
        running = false
        feeder.interrupt()
        try { codec.stop() } catch (_: Exception) {}
        codec.release()
    }
}
