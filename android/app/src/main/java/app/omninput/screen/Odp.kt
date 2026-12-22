// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

/** Hears the receiver: [json] says what happened (`t`: listening, pin, paired, started, frame, stopped, renamed,
 *  cinema.open, cinema.control, cinema.close, problem); [data] is a frame's bytes. Called on the receiver's threads. */
fun interface OdpListener {
    fun onEvent(json: String, data: ByteArray?)
}

/** The ODP receiver (odp-receiver, in Rust): pairing, sessions, the shared clock, frames, input back. */
object Odp {
    init {
        System.loadLibrary("odp_receiver")
    }

    /** Starts listening; returns the handle for the other calls (0 if every port is taken). */
    @JvmStatic external fun start(dir: String, name: String, caps: String, kiosk: Boolean, listener: OdpListener): Long
    @JvmStatic external fun pairing(handle: Long, open: Boolean)
    /** A meeting room's screen: a PIN always showing, each computer forgotten when it leaves. */
    @JvmStatic external fun room(handle: Long, on: Boolean)
    /** Names this screen on itself; empty goes back to the TV's own name. */
    @JvmStatic external fun rename(handle: Long, name: String)
    /** The sound output changed: the computer times it again (odp sync.output). */
    @JvmStatic external fun output(handle: Long, device: String, kind: String, reportedUs: Long)
    /** A key, as a USB HID usage (page 7) with its modifiers. */
    @JvmStatic external fun key(handle: Long, usage: Int, down: Boolean, modifiers: Int)
    @JvmStatic external fun pointer(handle: Long, x: Int, y: Int, buttons: Int, wheel: Short)
    @JvmStatic external fun decoderFailed(handle: Long, slot: Int)
    /** When a computer's sound plays: `{later_ms, live, grouped, earliest_ms}`. */
    @JvmStatic external fun timing(handle: Long, slot: Int): String
    /** Moves its sound (ms; below zero earlier), kept for that computer; returns what it became. */
    @JvmStatic external fun setLater(handle: Long, slot: Int, ms: Int): Int
    /** In step with other screens, or as soon as it comes. */
    @JvmStatic external fun setInStep(handle: Long, slot: Int, on: Boolean)
    @JvmStatic external fun latency(handle: Long, slot: Int, videoUs: Long)
    /** Fingers on the screen (0..65535 across the picture): ids, positions, states (0 down, 1 move, 2 up). */
    @JvmStatic external fun touch(handle: Long, ids: IntArray, xs: IntArray, ys: IntArray, states: IntArray)
    /** A stylus: where and how hard (0..65535), flags 1 in range, 2 tip, 4 button, 8 eraser. */
    @JvmStatic external fun pen(handle: Long, x: Int, y: Int, pressure: Int, flags: Int)
    /** A game controller's whole state (ODP 1.1): which (0..3), buttons, triggers 0..255, sticks with up positive. */
    @JvmStatic external fun pad(handle: Long, index: Int, buttons: Int, lt: Int, rt: Int, lx: Int, ly: Int, rx: Int, ry: Int)
    /** Whether the computer shown takes game controllers as controllers (else they go as keys). */
    @JvmStatic external fun controllersTaken(handle: Long): Boolean
    /** Sends a computer away (a meeting room's screen ending a presenter). */
    @JvmStatic external fun end(handle: Long, slot: Int)
    /** Which computer (slot) the remote and keyboard control, when several show here at once. */
    @JvmStatic external fun focus(handle: Long, slot: Int)
    @JvmStatic external fun cinemaStatus(handle: Long, positionMs: Long, playing: Boolean, error: String?)
    @JvmStatic external fun forget(handle: Long, id: String)
    /** `{port, fingerprint, name, hosts: [{id, name}]}`. */
    @JvmStatic external fun info(handle: Long): String
}
