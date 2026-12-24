// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.SystemClock
import android.text.Html
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextClock
import android.widget.TextView

/**
 * What the screen shows while nothing is cast: clearly Omninput, this screen's name large enough to read across a
 * room, and exactly what to do on the computer (the design's "Resting screen on a TV"). Sizes follow the screen
 * (laid out for 1280 by 720 and scaled to fit both ways), so it looks the same on a 720p box, a 4K TV, a tablet or a
 * phone's wider screen.
 */
class Resting(context: Context) : FrameLayout(context) {
    private val k = minOf(resources.displayMetrics.widthPixels / 1280f, resources.displayMetrics.heightPixels / 720f)
    private val name = text(84f, bold = true).apply { letterSpacing = -0.02f }
    private val lead = text(22f, color = MUTED).apply { text = "This screen is" }
    private var isRoom = false
    /** A tablet or phone (no remote): "tap" and "touch and hold" instead of the OK button. */
    var touch = false
    private val stepTwo = text(22f)
    // The PIN on one line, as large as the card takes.
    private val pin = text(56f, bold = true, color = GREEN).apply { letterSpacing = 0.04f; isSingleLine = true; visibility = GONE }
    private val footer = text(18f, color = MUTED)
    private val problem = text(22f, color = Color.rgb(0xFF, 0xB4, 0xA8)).apply { visibility = GONE }
    private var screenName = ""
    /** Against burn-in: when someone last did something here; the screen dims after a quiet spell. */
    private var quietSince = SystemClock.uptimeMillis()
    private val shade = ColorDrawable(Color.argb(140, 0, 0, 0))
    private val tick = object : Runnable {
        override fun run() {
            drift()
            postDelayed(this, 30_000)
        }
    }

    init {
        setWillNotDraw(false)
        val top = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ImageView(context).apply { setImageResource(R.drawable.omninput_tile); importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO }, LinearLayout.LayoutParams(px(40f), px(40f)))
            addView(text(26f, bold = true).apply { text = "Omninput"; setPadding(px(14f), 0, 0, 0) })
        }
        addView(top, at(72f, 56f))
        addView(TextClock(context).apply {
            setTextColor(MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, px(26f).toFloat())
        }, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.TOP).apply {
            topMargin = px(62f); rightMargin = px(72f)
        })
        val heading = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            addView(lead)
            addView(name)
            addView(problem)
        }
        addView(heading, at(72f, 196f))
        val cards = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            // Both cards as tall as the taller one.
            addView(card("1", text(22f).apply { text = html("On your computer, open <b>Omninput</b>, then <b>Screens</b>.") }),
                LinearLayout.LayoutParams(px(320f), LinearLayout.LayoutParams.MATCH_PARENT))
            addView(card("2", LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(stepTwo)
                addView(pin)
            }), LinearLayout.LayoutParams(px(320f), LinearLayout.LayoutParams.MATCH_PARENT).apply { leftMargin = px(16f) })
        }
        addView(cards, at(72f, 420f))
        addView(card(null, text(19f).apply { text = html("No Omninput yet?<br><font color='#6CC9EA'>omninput.app/get</font>") }),
            LayoutParams(px(300f), LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.TOP).apply { topMargin = px(420f); rightMargin = px(72f) })
        addView(footer, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.START or Gravity.BOTTOM).apply {
            leftMargin = px(72f); bottomMargin = px(44f)
        })
        show(null, "")
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        post(tick)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(tick)
        super.onDetachedFromWindow()
    }

    /**
     * Against burn-in (a resting screen can stay up for hours): everything over the background moves to a new place
     * every five minutes, round a small circle of eight, and after ten quiet minutes the screen dims, still readable.
     */
    private fun drift() {
        val (dx, dy) = PLACES[((System.currentTimeMillis() / 300_000) % PLACES.size).toInt()]
        for (i in 0 until childCount) getChildAt(i).apply { translationX = dx * k; translationY = dy * k }
        foreground = if (SystemClock.uptimeMillis() - quietSince > DIM_AFTER_MS) shade else null
    }

    /** Someone did something here (a key, a touch, a computer stopped showing): bright again. */
    fun wake() {
        quietSince = SystemClock.uptimeMillis()
        if (foreground != null) foreground = null
    }

    /** The screen's name, as computers list it. */
    fun name(n: String) {
        screenName = n
        name.text = n
    }

    /** Waiting (`pin` null) or showing a PIN to type on the computer; `address` for adding by hand. */
    fun show(pinCode: String?, address: String) {
        problem.visibility = GONE
        if (pinCode == null) {
            val ask = if (touch) "Tap the screen here if it asks for a PIN." else "Press <b>OK</b> here if it asks for a PIN."
            stepTwo.text = html("Choose <b>${esc(screenName.ifEmpty { "this screen" })}</b>. $ask")
            pin.visibility = GONE
        } else {
            stepTwo.text = html("Type this PIN on the computer:")
            pin.text = "${pinCode.take(3)} ${pinCode.drop(3)}"
            pin.visibility = VISIBLE
        }
        val hold = if (touch) "Touch and hold for this screen's settings" else "Press <b>&#9660;</b> for this screen's settings"
        footer.text = html(if (address.isEmpty()) hold else "Not listed? Add it by address: <b>${esc(address)}</b> · $hold")
    }

    /** A meeting room's screen: anyone in the room can show their screen with the PIN, which always shows. */
    fun room(on: Boolean) {
        isRoom = on
        lead.text = if (on) "Meeting room" else "This screen is"
    }

    /** Why this screen can't be reached (it isn't listening). */
    fun problem(text: String) {
        problem.text = text
        problem.visibility = VISIBLE
    }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(NIGHT)
        val w = width.toFloat()
        val h = height.toFloat()
        glow(canvas, w * 0.18f, h * 0.2f, w * 0.6f, Color.argb(41, 21, 201, 143))
        glow(canvas, w * 0.85f, h * 0.9f, w * 0.65f, Color.argb(56, 59, 110, 240))
    }

    private fun glow(canvas: Canvas, x: Float, y: Float, r: Float, color: Int) {
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.shader = RadialGradient(x, y, r, color, Color.TRANSPARENT, Shader.TileMode.CLAMP)
        canvas.drawCircle(x, y, r, p)
    }

    private fun card(number: String?, body: View): LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(px(22f), px(22f), px(22f), px(22f))
        background = GradientDrawable().apply {
            setColor(Color.argb(209, 18, 28, 37))
            cornerRadius = px(18f).toFloat()
            setStroke(maxOf(1, px(1f)), Color.rgb(0x22, 0x30, 0x3B))
        }
        if (number != null) addView(text(34f, bold = true, color = GREEN).apply { text = number })
        addView(body)
        layoutParams = LinearLayout.LayoutParams(px(300f), LinearLayout.LayoutParams.WRAP_CONTENT)
    }

    private fun text(size: Float, bold: Boolean = false, color: Int = INK) = TextView(context).apply {
        setTextColor(color)
        setTextSize(TypedValue.COMPLEX_UNIT_PX, size * k)
        setLineSpacing(0f, 1.15f)
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun at(x: Float, y: Float) = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
        leftMargin = px(x); topMargin = px(y); rightMargin = px(72f)
    }

    private fun px(v: Float) = (v * k).toInt()

    @Suppress("DEPRECATION")
    private fun html(s: String) = if (android.os.Build.VERSION.SDK_INT >= 24) Html.fromHtml(s, Html.FROM_HTML_MODE_LEGACY) else Html.fromHtml(s)

    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    companion object {
        /** The drift's places, in the 1280 x 720 layout's units (as the Xbox app's). */
        private val PLACES = arrayOf(0f to 0f, 10f to 4f, 14f to -6f, 4f to -12f, -8f to -10f, -14f to 0f, -10f to 10f, 2f to 12f)
        private const val DIM_AFTER_MS = 10 * 60_000L
        val NIGHT = Color.rgb(0x0A, 0x10, 0x16)
        val INK = Color.rgb(0xE9, 0xF1, 0xF5)
        val MUTED = Color.rgb(0xA3, 0xB3, 0xBD)
        val GREEN = Color.rgb(0x2E, 0xE0, 0xA4)
    }
}
