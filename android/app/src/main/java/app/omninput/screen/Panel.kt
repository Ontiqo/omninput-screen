// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.InputFilter
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/**
 * This screen's settings, as every Omninput screen draws them (omninput-screen SCREENS.md, "The settings panel"): a
 * panel 560 wide, centred over the resting screen darkened to 40%, with a title, a sentence when the page has one,
 * its lines (the chosen one outlined in green) and the keys' hint. Up and Down choose, OK does it, Back goes back a
 * page or closes; on a tablet or phone a line is tapped, and a tap outside the panel closes it.
 *
 * Over a computer's picture it sits at the top and leaves the picture as it is (`over`); Left and Right change the
 * chosen line (`change`), and it goes after 20 s without a key or a finger.
 */
class Panel(context: Context) : FrameLayout(context) {
    /** One page: its title, a sentence (or none), its lines, the line chosen first, and its hint. */
    class Page(val title: String, val text: String?, val lines: List<String>, val chosen: Int, val hint: String)

    private val k = minOf(resources.displayMetrics.widthPixels / 1280f, resources.displayMetrics.heightPixels / 720f)
    private val box = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(px(28f), px(28f), px(28f), px(28f))
        background = GradientDrawable().apply {
            setColor(Color.rgb(0x12, 0x1C, 0x25))
            cornerRadius = px(18f).toFloat()
            setStroke(maxOf(1, px(1f)), Color.rgb(0x22, 0x30, 0x3B))
        }
        isClickable = true
    }
    private var lines = listOf<TextView>()
    private var chosen = 0
    private var choose: (Int) -> Unit = {}
    private var back: () -> Unit = {}
    private var change: ((Int, Int) -> Unit)? = null
    private val gone = Runnable { close() }
    private var field: EditText? = null

    init {
        setBackgroundColor(Color.argb(153, 0, 0, 0))
        addView(box, LayoutParams(px(560f), LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        visibility = GONE
        setOnClickListener { back() }
    }

    val open get() = visibility == VISIBLE

    /** Shows `page`; `choose` gets the line chosen with OK (or a tap), `back` is Back's, `change` a line and -1 or 1. */
    fun show(page: Page, choose: (Int) -> Unit, back: () -> Unit, over: Boolean = false, change: ((Int, Int) -> Unit)? = null) {
        this.choose = choose
        this.back = back
        this.change = change
        place(over)
        field = null
        box.removeAllViews()
        heading(page)
        val big = page.lines.size <= 7
        lines = page.lines.mapIndexed { i, l ->
            text(if (big) 24f else 19f).apply {
                text = l
                isSingleLine = true
                ellipsize = android.text.TextUtils.TruncateAt.END
                gravity = Gravity.CENTER_VERTICAL
                setPadding(px(18f), 0, px(18f), 0)
                // A line that changes: a tap on its left half is Left, on its right half Right.
                var x = 0f
                setOnTouchListener { _, e -> x = e.x; false }
                setOnClickListener {
                    pick(i)
                    stay()
                    val c = this@Panel.change
                    if (c != null && l.startsWith("◀")) c(i, if (x < width / 2) -1 else 1) else this@Panel.choose(i)
                }
                box.addView(this, LinearLayout.LayoutParams(-1, px(if (big) 52f else 34f)).apply { bottomMargin = px(8f) })
            }
        }
        footer(page.hint)
        visibility = VISIBLE
        pick(page.chosen)
    }

    /** A page for typing a name: the field (the system's keyboard opens on it), Enter keeps it, Back leaves it. */
    fun ask(title: String, text: String, current: String, keep: (String) -> Unit, back: () -> Unit) {
        this.back = back
        this.choose = {}
        this.change = null
        place(false)
        box.removeAllViews()
        lines = listOf()
        heading(Page(title, text, listOf(), 0, ""))
        val f = EditText(context).apply {
            setText(current)
            setSelection(current.length)
            isSingleLine = true
            setTextColor(Resting.INK)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, 24f * k)
            filters = arrayOf(InputFilter.LengthFilter(64))
            imeOptions = EditorInfo.IME_ACTION_DONE
            background = outline(true)
            setPadding(px(18f), px(10f), px(18f), px(10f))
            setOnEditorActionListener { _, action, ev ->
                if (action == EditorInfo.IME_ACTION_DONE || ev?.keyCode == KeyEvent.KEYCODE_ENTER) {
                    keep(this.text.toString())
                    true
                } else false
            }
        }
        field = f
        box.addView(f, LinearLayout.LayoutParams(-1, LinearLayout.LayoutParams.WRAP_CONTENT).apply { bottomMargin = px(8f) })
        footer("Enter keeps the name · Back leaves it")
        visibility = VISIBLE
        f.requestFocus()
        post { context.getSystemService(InputMethodManager::class.java)?.showSoftInput(f, InputMethodManager.SHOW_IMPLICIT) }
    }

    private fun place(over: Boolean) {
        setBackgroundColor(if (over) Color.TRANSPARENT else Color.argb(153, 0, 0, 0))
        (box.layoutParams as LayoutParams).apply {
            gravity = if (over) Gravity.TOP or Gravity.CENTER_HORIZONTAL else Gravity.CENTER
            topMargin = if (over) px(28f) else 0
        }
        box.requestLayout()
        this.over = over
        stay()
    }

    private var over = false

    /** Over a picture it goes by itself, 20 s after the last key or tap. */
    private fun stay() {
        removeCallbacks(gone)
        if (over) postDelayed(gone, 20_000)
    }

    fun close() {
        removeCallbacks(gone)
        field?.let { context.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(it.windowToken, 0) }
        field = null
        visibility = GONE
    }

    /** A key while open: true when the panel took it. */
    fun key(event: KeyEvent): Boolean {
        if (field != null) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                if (event.action == KeyEvent.ACTION_UP) back()
                return true
            }
            return false
        }
        val code = event.keyCode
        val handled = code in listOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_BUTTON_A, KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_ESCAPE, KeyEvent.KEYCODE_MENU,
            KeyEvent.KEYCODE_SETTINGS, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT)
        if (!handled || lines.isEmpty() && code != KeyEvent.KEYCODE_BACK) return handled
        if (event.action != KeyEvent.ACTION_DOWN) return true
        stay()
        // Left and Right change the line, and go on while held.
        if (code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_DPAD_RIGHT) {
            change?.invoke(chosen, if (code == KeyEvent.KEYCODE_DPAD_LEFT) -1 else 1)
            return true
        }
        // A held OK (the hold that opened this panel, or a long press) chooses nothing; Up and Down still repeat.
        if (event.repeatCount > 0 && code != KeyEvent.KEYCODE_DPAD_UP && code != KeyEvent.KEYCODE_DPAD_DOWN) return true
        when (code) {
            KeyEvent.KEYCODE_DPAD_UP -> pick((chosen + lines.size - 1) % lines.size)
            KeyEvent.KEYCODE_DPAD_DOWN -> pick((chosen + 1) % lines.size)
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_BUTTON_A -> choose(chosen)
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_ESCAPE -> back()
            KeyEvent.KEYCODE_MENU, KeyEvent.KEYCODE_SETTINGS -> close()
        }
        return true
    }

    private fun pick(i: Int) {
        chosen = i.coerceIn(0, maxOf(0, lines.size - 1))
        lines.forEachIndexed { n, v -> v.background = outline(n == chosen) }
    }

    private fun heading(page: Page) {
        box.addView(text(30f, bold = true).apply {
            text = page.title
            // As large as fits the panel, 30 at most.
            val fits = (504f / (page.title.length.coerceAtLeast(1) * 0.6f)).coerceIn(20f, 30f)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, fits * k)
            isSingleLine = true
        }, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = px(18f) })
        page.text?.let { t ->
            box.addView(text(20f, color = Resting.MUTED).apply { text = t }, LinearLayout.LayoutParams(-1, -2).apply {
                leftMargin = px(18f); bottomMargin = px(10f)
            })
        }
    }

    private fun footer(hint: String) {
        box.addView(text(18f, color = Resting.MUTED).apply { text = hint }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = px(6f) })
    }

    private fun outline(on: Boolean) = GradientDrawable().apply {
        cornerRadius = px(12f).toFloat()
        if (on) {
            setColor(Color.argb(31, 0x2E, 0xE0, 0xA4))
            setStroke(maxOf(2, px(2f)), Resting.GREEN)
        } else setColor(Color.TRANSPARENT)
    }

    private fun text(size: Float, bold: Boolean = false, color: Int = Resting.INK) = TextView(context).apply {
        setTextColor(color)
        setTextSize(TypedValue.COMPLEX_UNIT_PX, size * k)
        if (bold) typeface = Typeface.DEFAULT_BOLD
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
    }

    private fun px(v: Float) = (v * k).toInt()
}
