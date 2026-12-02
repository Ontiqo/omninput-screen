// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.content.ComponentName
import android.content.Context
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.service.notification.NotificationListenerService

/** Lets the app see other apps' media sessions (Android grants that with notification access). It does nothing else. */
class MediaAccess : NotificationListenerService()

/**
 * Cinema on this TV (odp L7): the title plays in the service's own app, and this follows the casting computer's
 * position on the shared clock through that app's media session: it seeks when more than a second off, and plays
 * or pauses with it. Status goes back once a second.
 */
class Cinema(private val context: Context, private val status: (positionMs: Long, playing: Boolean, error: String?) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private var target: Target? = null
    private var lastSeek = 0L
    private var running = false

    /** At `atUs` (this computer's clock, microseconds since 1970) the title was at `positionMs`. */
    data class Target(val positionMs: Long, val rate: Double, val playing: Boolean, val atUs: Long) {
        fun expectedMs(nowUs: Long): Long =
            if (playing && nowUs > atUs) positionMs + ((nowUs - atUs) / 1000.0 * rate).toLong() else positionMs
    }

    fun follow(t: Target) {
        target = t
        if (!running) {
            running = true
            main.post(tick)
        }
    }

    /** The title closes on the casting computer: it pauses here, and the cast comes back. */
    fun stop() {
        running = false
        target = null
        main.removeCallbacks(tick)
        controller().first?.transportControls?.pause()
    }

    /** The playing app's session (not this app's), or null; "needs_access" when notification access isn't granted. */
    private fun controller(): Pair<MediaController?, String?> {
        val msm = context.getSystemService(MediaSessionManager::class.java)
        return try {
            val sessions = msm.getActiveSessions(ComponentName(context, MediaAccess::class.java))
            sessions.firstOrNull { it.packageName != context.packageName && it.playbackState != null } to null
        } catch (e: SecurityException) {
            null to "needs_access"
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!running) return
            val t = target ?: return
            val (c, error) = controller()
            val state = c?.playbackState
            if (c == null || state == null) {
                // The service's app is still starting, or nothing plays yet.
                status(t.expectedMs(nowUs()), false, error)
            } else {
                val now = nowUs()
                val playing = state.state == PlaybackState.STATE_PLAYING
                val position = if (playing) state.position + ((SystemClock.elapsedRealtime() - state.lastPositionUpdateTime) * state.playbackSpeed).toLong() else state.position
                val expected = t.expectedMs(now)
                val controls = c.transportControls
                if (t.playing && !playing) controls.play()
                if (!t.playing && playing) controls.pause()
                // Seeking costs a rebuffer: only when well off, and not again straight after.
                if (Math.abs(expected - position) > 1000 && SystemClock.elapsedRealtime() - lastSeek > 3000) {
                    controls.seekTo(expected + if (t.playing) 300 else 0)
                    lastSeek = SystemClock.elapsedRealtime()
                }
                status(position, playing, null)
            }
            main.postDelayed(this, 1000)
        }
    }

    private fun nowUs() = System.currentTimeMillis() * 1000
}
