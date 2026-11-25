package app.omninput.screen

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/** The cast's sound (odp L4 PCM: 16-bit, 48 kHz stereo, 10 ms a frame), each frame played at its time. */
class Sound {
    private class Frame(val pcm: ByteArray, val playAtUs: Long)

    private val frames = ArrayBlockingQueue<Frame>(100)
    private val track: AudioTrack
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

    private fun play() {
        while (running) {
            val f = try { frames.poll(200, TimeUnit.MILLISECONDS) } catch (e: InterruptedException) { break } ?: continue
            if (f.playAtUs > 0) {
                val now = System.currentTimeMillis() * 1000
                // Too late to be in step: skipped. Early: waits until it's due (less the track's own buffer).
                if (now > f.playAtUs + 100_000) continue
                val wait = (f.playAtUs - now - 40_000) / 1000
                if (wait > 0) try { Thread.sleep(minOf(wait, 500)) } catch (e: InterruptedException) { break }
            }
            track.write(f.pcm, 0, f.pcm.size)
        }
    }

    fun stop() {
        running = false
        try { track.stop() } catch (_: Exception) {}
        track.release()
    }
}
