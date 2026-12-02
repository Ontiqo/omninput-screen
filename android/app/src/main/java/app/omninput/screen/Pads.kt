// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent

/**
 * Game controllers as controllers (ODP 1.1), for a computer that takes them (`Odp.controllersTaken`): each connected
 * controller's whole state, up to four, sent on every change (the library repeats it as the protocol asks).
 */
object Pads {
    private class State(val index: Int) {
        var buttons = 0
        var lt = 0
        var rt = 0
        var lx = 0
        var ly = 0
        var rx = 0
        var ry = 0
        var hat = 0
    }

    private val byDevice = HashMap<Int, State>()

    // odp::input::pad bits.
    private const val UP = 1024
    private const val DOWN = 2048
    private const val LEFT = 4096
    private const val RIGHT = 8192

    private val buttonBits = mapOf(
        KeyEvent.KEYCODE_BUTTON_A to 1,
        KeyEvent.KEYCODE_BUTTON_B to 2,
        KeyEvent.KEYCODE_BUTTON_X to 4,
        KeyEvent.KEYCODE_BUTTON_Y to 8,
        KeyEvent.KEYCODE_BUTTON_L1 to 16,
        KeyEvent.KEYCODE_BUTTON_R1 to 32,
        KeyEvent.KEYCODE_BUTTON_SELECT to 64,
        KeyEvent.KEYCODE_BUTTON_START to 128,
        KeyEvent.KEYCODE_BUTTON_THUMBL to 256,
        KeyEvent.KEYCODE_BUTTON_THUMBR to 512,
        KeyEvent.KEYCODE_DPAD_UP to UP,
        KeyEvent.KEYCODE_DPAD_DOWN to DOWN,
        KeyEvent.KEYCODE_DPAD_LEFT to LEFT,
        KeyEvent.KEYCODE_DPAD_RIGHT to RIGHT,
        KeyEvent.KEYCODE_BUTTON_MODE to 16384,
    )

    private fun isPad(source: Int) =
        source and InputDevice.SOURCE_GAMEPAD == InputDevice.SOURCE_GAMEPAD || source and InputDevice.SOURCE_JOYSTICK == InputDevice.SOURCE_JOYSTICK

    private fun state(deviceId: Int): State? =
        byDevice[deviceId] ?: (0 until 4).firstOrNull { i -> byDevice.values.none { it.index == i } }?.let { State(it).also { s -> byDevice[deviceId] = s } }

    private fun send(handle: Long, s: State) =
        Odp.pad(handle, s.index, s.buttons or s.hat, s.lt, s.rt, s.lx, s.ly, s.rx, s.ry)

    /** A controller's button: true when taken (it went as a controller). */
    fun key(handle: Long, event: KeyEvent): Boolean {
        if (!isPad(event.source)) return false
        val bit = buttonBits[event.keyCode] ?: return false
        val s = state(event.deviceId) ?: return false
        s.buttons = if (event.action == KeyEvent.ACTION_DOWN) s.buttons or bit else s.buttons and bit.inv()
        send(handle, s)
        return true
    }

    /** A controller's sticks, triggers and hat: true when taken. */
    fun motion(handle: Long, ev: MotionEvent): Boolean {
        if (!ev.isFromSource(InputDevice.SOURCE_JOYSTICK) || ev.actionMasked != MotionEvent.ACTION_MOVE) return false
        val s = state(ev.deviceId) ?: return false
        fun axis(a: Int) = ev.getAxisValue(a)
        fun stick(v: Float) = (v.coerceIn(-1f, 1f) * 32767).toInt()
        fun trigger(v: Float) = (v.coerceIn(0f, 1f) * 255).toInt()
        s.lx = stick(axis(MotionEvent.AXIS_X))
        // Android's Y axes grow downwards; ODP's sticks are up positive.
        s.ly = -stick(axis(MotionEvent.AXIS_Y))
        s.rx = stick(axis(MotionEvent.AXIS_Z))
        s.ry = -stick(axis(MotionEvent.AXIS_RZ))
        s.lt = trigger(maxOf(axis(MotionEvent.AXIS_LTRIGGER), axis(MotionEvent.AXIS_BRAKE)))
        s.rt = trigger(maxOf(axis(MotionEvent.AXIS_RTRIGGER), axis(MotionEvent.AXIS_GAS)))
        val hx = axis(MotionEvent.AXIS_HAT_X)
        val hy = axis(MotionEvent.AXIS_HAT_Y)
        s.hat = (if (hx < -0.5f) LEFT else if (hx > 0.5f) RIGHT else 0) or (if (hy < -0.5f) UP else if (hy > 0.5f) DOWN else 0)
        send(handle, s)
        return true
    }

    /** Controllers unplugged or the cast ended: their slots free. */
    fun reset() = byDevice.clear()
}
