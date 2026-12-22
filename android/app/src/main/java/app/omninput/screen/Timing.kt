// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

/** The panel's line for a computer's sound (the receiver keeps the timing itself, odp timing.rs). */
object Timing {
    /** What one press of Left or Right moves the sound (ms). */
    const val STEP = 5

    fun line(laterMs: Int) = "◀  Sound timing: " + when {
        laterMs > 0 -> "$laterMs ms later"
        laterMs < 0 -> "${-laterMs} ms earlier"
        else -> "normal"
    } + "  ▶"
}
