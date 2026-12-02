// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** The TV app's sound playout against a model sound device (48 samples a millisecond, a fixed output delay). */
class PlayoutTest {
    /** A device: what's queued plays out in real time; the next written sample is heard after the queue and [delayUs]. */
    private class Device(var delayUs: Long) {
        var queuedUs = 0.0
        fun lands(nowUs: Long) = nowUs + queuedUs.toLong() + delayUs
        fun write(out: Playout.Out) { queuedUs += (out.silence + out.samples.size / 2) * 1000.0 / 48 }
        fun tick(us: Long) { queuedUs = maxOf(0.0, queuedUs - us) }
    }

    private val frame = ShortArray(960) { (it % 100).toShort() }

    /** Runs [frames] frames 10 ms apart, each due 100 ms after it's made; returns each frame's error (lands - due). */
    private fun run(p: Playout, d: Device, frames: Int, change: (Int) -> Unit = {}): List<Long> {
        val errors = ArrayList<Long>()
        var now = 0L
        for (k in 0 until frames) {
            change(k)
            val due = k * 10_000L + 100_000
            val e = d.lands(now) - due
            p.frame(frame, due, d.lands(now))?.let {
                assertTrue("a frame with no sound at $k", it.samples.isNotEmpty())
                d.write(it)
                errors.add(e)
            }
            now += 10_000
            d.tick(10_000)
        }
        return errors
    }

    @Test
    fun soundStartsOnTimeAndStaysThere() {
        val p = Playout()
        val d = Device(delayUs = 40_000)
        val errors = run(p, d, 300)
        // The first frame waits for its time (silence before it), then everything lands within a millisecond.
        assertTrue(errors.drop(5).all { abs(it) < 1_000 })
    }

    @Test
    fun aLastingJumpIsEasedOutWithoutGaps() {
        val p = Playout()
        val d = Device(delayUs = 40_000)
        // At frame 200 the output starts taking 30 ms longer (a soundbar woke up): eased out a few ms a frame.
        val errors = run(p, d, 400) { k -> if (k == 200) d.delayUs += 30_000 }
        val after = errors.drop(230)
        assertTrue("still ${after.maxOf { abs(it) }} us off", after.all { abs(it) < 2_000 })
    }

    @Test
    fun aSmallSteadyErrorIsTakenOutBySpeedAlone() {
        val p = Playout()
        val d = Device(delayUs = 40_000)
        // 8 ms (under the resync threshold): only a tiny speed change (at most 0.2%: about 2 ms a second), then within
        // 2 ms (screens are heard together within 5 ms).
        val errors = run(p, d, 900) { k -> if (k == 100) d.delayUs += 8_000 }
        assertEquals(0, errors.drop(700).count { abs(it) > 2_000 })
    }
}
