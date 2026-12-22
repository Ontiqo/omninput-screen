// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

package app.omninput.screen

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.media.MediaDrm
import android.net.ConnectivityManager
import android.net.Uri
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.KeyEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.net.Inet4Address
import java.util.UUID

/** The screen: says how to cast here while nothing shows, shows a computer's screen while it casts, and sends the
 *  remote's keys back to it. */
/** The app's one receiver, its announcement on the network, and the screen its events go to now. */
object Receiver : OdpListener {
    var handle = 0L
    @Volatile var screen: MainActivity? = null
    private var announced: NsdManager.RegistrationListener? = null
    private var announcing = ""
    private val tag = java.util.Random().nextInt(0x10000).toString(16).padStart(4, '0')

    override fun onEvent(json: String, data: ByteArray?) {
        screen?.onEvent(json, data)
    }

    /**
     * Announces this screen (once for the process; again only when its name changes), under a service name of its own
     * for this start; it tries again after 2 s if registering fails.
     */
    fun advertise(context: android.content.Context, name: String, port: Int, fingerprint: String, attempt: Int = 0) {
        val key = "$name:$port"
        if (attempt == 0 && announcing == key && announced != null) return
        val nsd = context.getSystemService(NsdManager::class.java)
        announced?.let { runCatching { nsd.unregisterService(it) } }
        announcing = key
        // A name of its own for this start (Android keeps an earlier start's registration and refuses the same name
        // again, without saying so); computers show the name inside the announcement, not this one.
        val shown = "$name ($tag)"
        val info = NsdServiceInfo().apply {
            serviceName = shown
            serviceType = "_odp-receiver._tcp"
            this.port = port
            setAttribute("v", "1.0")
            setAttribute("fp", fingerprint)
            setAttribute("name", name)
            setAttribute("role", "receiver")
            // How someone here brings up the PIN (odp 1.3): a TV's remote, or a tap on a tablet or phone.
            setAttribute("pin", if (context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK)) "remote" else "touch")
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(s: NsdServiceInfo) {
                android.util.Log.i("OmninputScreen", "announced as ${s.serviceName} on port $port")
            }
            override fun onRegistrationFailed(s: NsdServiceInfo, code: Int) {
                android.util.Log.w("OmninputScreen", "announcing as $shown failed ($code)")
                announced = null
                if (attempt < 3) android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ advertise(context, name, port, fingerprint, attempt + 1) }, 2000)
            }
            override fun onServiceUnregistered(s: NsdServiceInfo) {}
            override fun onUnregistrationFailed(s: NsdServiceInfo, code: Int) {}
        }
        announced = listener
        runCatching { nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener) }
    }
}

private const val FORGET = "Forget the computers paired here…"

class MainActivity : Activity(), OdpListener {
    private val main = Handler(Looper.getMainLooper())
    private var handle = 0L
    /** Where the computers showing here go: one tile each, side by side when there are several. */
    private lateinit var stage: FrameLayout
    private lateinit var waiting: Resting
    @Volatile private var sound: Sound? = null
    /** The computers showing here, in the order they started. */
    private val tiles = ArrayList<Tile>()
    /** The same by slot, for frames arriving on the receiver's threads. */
    private val bySlot = java.util.concurrent.ConcurrentHashMap<Int, Tile>()
    /** The slot the remote controls and whose sound plays. */
    @Volatile private var focused = 0
    private val showing get() = tiles.isNotEmpty()
    /** The PIN on offer (a meeting room's code), and the badge that keeps it in view while computers show. */
    private var pin: String? = null
    private lateinit var code: TextView
    /** How to bring this screen's panel over a picture, for 5 s when one starts. */
    private lateinit var hint: TextView
    private val unhint = Runnable { hint.visibility = View.GONE }
    private var port = 0
    private var fingerprint = ""
    private var problemShown = false
    /** Something to say on the resting screen (a computer that stopped answering, a PIN that didn't match), and since
     *  when: it goes after a minute, or once a computer pairs or shows. */
    private var said: Pair<String, Long>? = null
    /** This screen's settings (Panel.kt), drawn over the resting screen; they close when a computer starts showing. */
    private lateinit var panel: Panel
    /** A meeting room's screen (kept in the app's settings). */
    private var room = false

    /** Where this screen's sound comes out, as the computer is told (it tunes again when it changes). */
    private fun reportOutput() {
        if (handle == 0L) return
        val am = getSystemService(android.media.AudioManager::class.java)
        val outs = am.getDevices(android.media.AudioManager.GET_DEVICES_OUTPUTS).toList()
        fun of(vararg types: Int) = outs.firstOrNull { it.type in types }
        val pick = of(android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
            ?: of(android.media.AudioDeviceInfo.TYPE_USB_DEVICE, android.media.AudioDeviceInfo.TYPE_USB_HEADSET)
            ?: of(android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES, android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET)
            ?: of(android.media.AudioDeviceInfo.TYPE_HDMI_ARC, 29 /* TYPE_HDMI_EARC */)
            ?: of(android.media.AudioDeviceInfo.TYPE_HDMI)
            ?: outs.firstOrNull()
        val kind = when (pick?.type) {
            android.media.AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "bluetooth"
            android.media.AudioDeviceInfo.TYPE_USB_DEVICE, android.media.AudioDeviceInfo.TYPE_USB_HEADSET -> "usb"
            android.media.AudioDeviceInfo.TYPE_WIRED_HEADPHONES, android.media.AudioDeviceInfo.TYPE_WIRED_HEADSET -> "headphones"
            android.media.AudioDeviceInfo.TYPE_HDMI, android.media.AudioDeviceInfo.TYPE_HDMI_ARC, 29 -> "hdmi"
            else -> "speaker"
        }
        Odp.output(handle, "${pick?.type ?: 0}:${pick?.productName ?: ""}", kind, 0)
    }

    private val outputs = object : android.media.AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out android.media.AudioDeviceInfo>) = reportOutput()
        override fun onAudioDevicesRemoved(removed: Array<out android.media.AudioDeviceInfo>) = reportOutput()
    }

    private fun setRoom(on: Boolean) {
        room = on
        getSharedPreferences("screen", MODE_PRIVATE).edit().putBoolean("room", on).apply()
        Odp.room(handle, on)
        waiting.room(on)
        if (::code.isInitialized) showCode()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        stage = FrameLayout(this)
        stage.addOnLayoutChangeListener { _, l, t, r, b, ol, ot, or_, ob -> if (r - l != or_ - ol || b - t != ob - ot) arrange() }
        root.addView(stage, FrameLayout.LayoutParams(-1, -1))
        waiting = Resting(this)
        waiting.touch = touchDevice
        root.addView(waiting, FrameLayout.LayoutParams(-1, -1))
        // A screen reader (TalkBack) can't make the raw tap and touch-and-hold the gestures take: on a tablet or phone
        // the resting screen offers them as its own actions, said in words.
        if (touchDevice) {
            if (android.os.Build.VERSION.SDK_INT >= 28) waiting.isScreenReaderFocusable = true
            waiting.accessibilityDelegate = object : android.view.View.AccessibilityDelegate() {
                override fun onInitializeAccessibilityNodeInfo(host: android.view.View, info: android.view.accessibility.AccessibilityNodeInfo) {
                    super.onInitializeAccessibilityNodeInfo(host, info)
                    info.isClickable = true
                    info.isLongClickable = true
                    info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK, "Show a PIN"))
                    info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_LONG_CLICK, "This screen's settings"))
                }
                override fun performAccessibilityAction(host: android.view.View, action: Int, args: android.os.Bundle?): Boolean = when (action) {
                    android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK -> {
                        if (handle != 0L && !showing) Odp.pairing(handle, true)
                        true
                    }
                    android.view.accessibility.AccessibilityNodeInfo.ACTION_LONG_CLICK -> {
                        openSettings()
                        true
                    }
                    else -> super.performAccessibilityAction(host, action, args)
                }
            }
        }
        // A meeting room's code stays in a corner while someone shows their screen, so the next person can join.
        val d = resources.displayMetrics.density
        val badge = {
            TextView(this).apply {
                setTextColor(Resting.INK)
                textSize = 18f
                setPadding((16 * d).toInt(), (10 * d).toInt(), (16 * d).toInt(), (10 * d).toInt())
                background = android.graphics.drawable.GradientDrawable().apply {
                    setColor(Color.argb(209, 18, 28, 37))
                    cornerRadius = 12 * d
                }
                visibility = View.GONE
            }
        }
        code = badge()
        hint = badge()
        root.addView(hint, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = (24 * d).toInt() })
        root.addView(code, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, (24 * d).toInt(), (24 * d).toInt()) })
        panel = Panel(this)
        root.addView(panel, FrameLayout.LayoutParams(-1, -1))
        setContentView(root)
        // Ask the TV for its low-latency (game) mode over HDMI: it skips its own picture processing, which can add
        // 30-100 ms, so the cast follows the computer closely (Android 11 and later; a TV without it ignores this).
        if (android.os.Build.VERSION.SDK_INT >= 30) window.setPreferMinimalPostProcessing(true)

        val name = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: android.os.Build.MODEL
        // One receiver for the app's whole process (it listens as long as the process lives): a screen made again
        // (after sleep, or reopened) uses it, so the port stays the same and computers find the screen where it was.
        Receiver.screen = this
        if (Receiver.handle == 0L) Receiver.handle = Odp.start(filesDir.absolutePath, name, caps().toString(), true, Receiver)
        handle = Receiver.handle
        if (handle == 0L) {
            if (!problemShown) waiting.problem("Couldn't start listening for computers.")
            return
        }
        val info = JSONObject(Odp.info(handle))
        port = info.getInt("port")
        fingerprint = info.getString("fingerprint")
        waiting.name(info.getString("name"))
        advertise(info.getString("name"))
        if (getSharedPreferences("screen", MODE_PRIVATE).getBoolean("room", false)) setRoom(true)
        getSystemService(android.media.AudioManager::class.java).registerAudioDeviceCallback(outputs, main)
        showWaiting(null)
    }

    /** Computers on the network find this screen (odp L0: DNS-SD `_odp-receiver._tcp`) for Add a screen. */
    private fun advertise(name: String) {
        Receiver.advertise(applicationContext, name, port, fingerprint)
    }

    /** Kiosk mode: pinned whenever the screen is in front (Kiosk.kt). */
    override fun onResume() {
        super.onResume()
        Kiosk.enter(this)
    }

    override fun onDestroy() {
        if (Receiver.screen === this) Receiver.screen = null
        runCatching { getSystemService(android.media.AudioManager::class.java).unregisterAudioDeviceCallback(outputs) }
        super.onDestroy()
    }

    /** What this screen can do, for the host (`hello.caps`). */
    private fun caps(): JSONObject {
        val dm = resources.displayMetrics
        // Each codec this device decodes: H.264 always; HEVC when it has a decoder for it, said to be in hardware or
        // not (the host only chooses HEVC in hardware by itself). The largest picture each takes, at most 4K.
        val decode = JSONArray()
        for ((name, mime) in listOf("h264" to "video/avc", "hevc" to "video/hevc", "av1" to "video/av01")) {
            val infos = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
                .filter { !it.isEncoder && it.supportedTypes.any { t -> t.equals(mime, true) } }
            if (infos.isEmpty() && name != "h264") continue
            val hw = infos.any { i ->
                if (android.os.Build.VERSION.SDK_INT >= 29) i.isHardwareAccelerated
                else !i.name.startsWith("OMX.google.") && !i.name.startsWith("c2.android.")
            }
            val caps = infos.mapNotNull { runCatching { it.getCapabilitiesForType(mime).videoCapabilities }.getOrNull() }
                .maxByOrNull { it.supportedWidths.upper.toLong() * it.supportedHeights.upper }
            val maxW = minOf(caps?.supportedWidths?.upper ?: 1920, 3840)
            val maxH = minOf(caps?.supportedHeights?.upper ?: 1080, 2160)
            decode.put(JSONObject().put("codec", name).put("max_w", maxW).put("max_h", maxH).put("max_fps", 60).put("hw", hw || name == "h264"))
        }
        // How many pictures it plays at once (ODP 1.5 caps.streams): the H.264 decoders' own limit on instances, those in
        // hardware first (cheap sticks often allow one or two); more than four is said as four. A computer more than this
        // has its picture combined with the others' by one of them.
        val avc = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && it.supportedTypes.any { t -> t.equals("video/avc", true) } }
        val avcHw = avc.filter { if (android.os.Build.VERSION.SDK_INT >= 29) it.isHardwareAccelerated else !it.name.startsWith("OMX.google.") && !it.name.startsWith("c2.android.") }
        val streams = (avcHw.ifEmpty { avc }).maxOfOrNull { runCatching { it.getCapabilitiesForType("video/avc").maxSupportedInstances }.getOrDefault(1) }?.coerceIn(1, 4) ?: 1
        val cinema = JSONArray()
        val widevine = UUID(-0x121074568629b532L, -0x5c37d8232ae2de13L)
        if (MediaDrm.isCryptoSchemeSupported(widevine)) cinema.put("widevine")
        return JSONObject()
            .put("decode", decode)
            .put("streams", streams)
            .put("display", JSONObject().put("w", dm.widthPixels).put("h", dm.heightPixels).put("refresh", JSONArray().put(refreshRate())))
            .put("audio_channels", 2)
            .put("keyboard", true)
            .put("pointer", false)
            // Game controllers go as controllers to a computer that takes them (ODP 1.1), else as keys.
            .put("controllers", 4)
            .put("cinema", cinema)
    }

    @Suppress("DEPRECATION")
    private fun refreshRate(): Int = windowManager.defaultDisplay.refreshRate.toInt()

    /** This TV's address on the network, for "Add a screen" on the computer. */
    private fun address(): String {
        val cm = getSystemService(ConnectivityManager::class.java)
        val props = cm.getLinkProperties(cm.activeNetwork) ?: return "?"
        val ip = props.linkAddresses.map { it.address }.firstOrNull { it is Inet4Address && !it.isLoopbackAddress } ?: return "?"
        return "${ip.hostAddress}:$port"
    }

    private fun showWaiting(pin: String?) {
        waiting.visibility = View.VISIBLE
        waiting.show(pin, address())
        said?.let { (text, at) ->
            val left = 60_000 - (android.os.SystemClock.uptimeMillis() - at)
            if (left > 0) {
                waiting.problem(text)
                main.postDelayed({ if (said?.second == at) { said = null; if (!showing) showWaiting(this.pin) } }, left)
            } else {
                said = null
            }
        }
    }

    override fun onEvent(json: String, data: ByteArray?) {
        val e = JSONObject(json)
        when (e.getString("t")) {
            // Frames go straight to their tile's decoder (off the main thread).
            "frame" -> bySlot[e.optInt("slot")]?.decoder?.push(data ?: return, e.getLong("show_at_us"), e.getLong("captured_us"), e.getBoolean("key"))
            // The cast's sound, when the computer sends it (this screen says it plays two channels): with several
            // computers showing, the focused one's.
            "audio" -> if (e.optInt("slot") == focused) (sound ?: Sound().also { sound = it }).push(data ?: return, e.getLong("play_at_us"))
            else -> main.post { handle(e) }
        }
    }

    private fun handle(e: JSONObject) {
        when (e.getString("t")) {
            "pin" -> {
                pin = e.optString("pin").takeIf { !e.isNull("pin") }
                showCode()
                if (!showing) showWaiting(pin)
            }
            "paired" -> {
                said = null
                if (!showing) showWaiting(pin)
            }
            // Before it starts, the reason it couldn't; once listening, what went wrong, on the resting screen.
            "problem" -> {
                android.util.Log.w("OmninputScreen", e.optString("text"))
                if (handle == 0L) {
                    problemShown = true
                    waiting.problem("Couldn't start listening for computers: ${e.optString("text")}.")
                } else {
                    said = e.optString("text") to android.os.SystemClock.uptimeMillis()
                    if (!showing) showWaiting(pin)
                }
            }
            "started" -> {
                said = null
                // The settings close: the picture has the screen and the remote.
                panel.close()
                // A cast shows even when another app is in front (a film from Cinema, the home screen).
                startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                waiting.visibility = View.GONE
                reportOutput()
                val slot = e.optInt("slot")
                android.util.Log.i("OmninputScreen", "showing ${e.optString("host")} in slot $slot (${e.optInt("w")}x${e.optInt("h")}, part ${e.opt("region")})")
                // A computer starting again keeps its tile; a new one gets the next (and the remote, as the receiver
                // gives it).
                val tile = bySlot[slot] ?: Tile(slot).also { t ->
                    tiles.add(t)
                    bySlot[slot] = t
                    stage.addView(t.cell)
                }
                setFocus(slot)
                // Screen readers say whose screen each tile shows.
                tile.host = e.optString("host")
                tile.cell.contentDescription = "${tile.host}'s screen"
                tile.region = e.optJSONObject("region")?.let { o ->
                    val f = { k: String -> o.optInt(k).toDouble() / 65535.0 }
                    doubleArrayOf(f("x"), f("y"), maxOf(f("w"), 0.01), maxOf(f("h"), 0.01))
                }
                tile.start(e.getInt("w"), e.getInt("h"), e.optString("codec", "h264"))
                arrange()
                showCode()
                hint.text = if (touchDevice) "Hold a finger here for this screen's sound and stop" else "Hold Back for this screen's sound and stop"
                hint.visibility = View.VISIBLE
                main.removeCallbacks(unhint)
                main.postDelayed(unhint, 5_000)
            }
            "stopped" -> {
                val tile = bySlot.remove(e.optInt("slot")) ?: return
                if (tile.slot == focused) panel.close()
                hint.visibility = View.GONE
                tile.stop()
                waiting.wake()
                tiles.remove(tile)
                stage.removeView(tile.cell)
                if (focused == tile.slot) setFocus(tiles.lastOrNull()?.slot ?: 0)
                arrange()
                showCode()
                if (!showing) showWaiting(pin)
            }
            "renamed" -> {
                waiting.name(e.getString("name"))
                if (!showing) showWaiting(pin)
                advertise(e.getString("name"))
            }
            "cinema.open" -> {
                openTitle(e.getString("url"))
                cinema.follow(target(e))
            }
            "cinema.control" -> cinema.follow(target(e))
            "cinema.close" -> {
                cinema.stop()
                startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
            }
        }
    }

    private val cinema by lazy { Cinema(this) { pos, playing, error -> Odp.cinemaStatus(handle, pos, playing, error) } }

    private fun target(e: JSONObject) = Cinema.Target(e.getLong("position_ms"), e.optDouble("rate", 1.0), e.getBoolean("playing"), e.getLong("at_us"))

    /** Cinema: the title plays in the service's own app on this TV (it is signed in there). */
    private fun openTitle(url: String) {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        // No app here opens it (Google TV has no browser): the computer hears why, and the TV shows nothing.
        if (packageManager.queryIntentActivities(intent, 0).isEmpty()) {
            Odp.cinemaStatus(handle, 0, false, "unavailable")
            return
        }
        try {
            startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            Odp.cinemaStatus(handle, 0, false, "unavailable")
        }
    }

    /**
     * One computer showing here (a receiver slot): its own surface and decoder in its tile of the screen. The picture
     * keeps the cast's shape (the largest box that fits, centred), or, on a screen of a wall, its part of the picture
     * (`region`, fractions x, y, w, h) fills the tile: the surface made as much larger as the part is smaller and moved
     * so the part is in view (the tile clips the rest).
     */
    private inner class Tile(val slot: Int) {
        val cell = FrameLayout(this@MainActivity).apply { clipChildren = true }
        val surface = SurfaceView(this@MainActivity)
        /** A thin frame round the tile the remote controls, when there are several. */
        val frame = View(this@MainActivity)
        var ready = false
        @Volatile var decoder: Decoder? = null
        var region: DoubleArray? = null
        /** Its computer's name. */
        var host = ""
        /** The picture's size (as the cast said, then as decoded). */
        var size = 0 to 0
        var wanted = false

        init {
            surface.holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(h: SurfaceHolder) { ready = true; if (wanted) start(size.first, size.second) }
                override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, hh: Int) {}
                override fun surfaceDestroyed(h: SurfaceHolder) { ready = false; decoder?.stop(); decoder = null }
            })
            cell.addView(surface, FrameLayout.LayoutParams(-1, -1))
            cell.addView(frame, FrameLayout.LayoutParams(-1, -1))
        }

        /** The codec its computer sends ("h264" or "hevc"). */
        var codec = "h264"

        fun start(w: Int, h: Int, codec: String = this.codec) {
            decoder?.stop()
            decoder = null
            this.codec = codec
            size = w to h
            wanted = true
            fit()
            if (!ready) return
            decoder = try {
                Decoder(surface.holder.surface, w, h, when (codec) { "hevc" -> "video/hevc"; "av1" -> "video/av01"; else -> "video/avc" }, failed = { Odp.decoderFailed(handle, slot) }, measured = { Odp.latency(handle, slot, it) }, sized = { vw, vh -> main.post { size = vw to vh; fit() } })
            } catch (e: Exception) {
                null
            }
            // The decoder starts on a key frame.
            Odp.decoderFailed(handle, slot)
        }

        fun stop() {
            wanted = false
            decoder?.stop()
            decoder = null
        }

        fun fit() {
            val lp = cell.layoutParams as? FrameLayout.LayoutParams ?: return
            val (cw, ch) = lp.width to lp.height
            val (w, h) = size
            surface.translationX = 0f
            surface.translationY = 0f
            region?.let { (x, y, fw, fh) ->
                val big = FrameLayout.LayoutParams((cw / fw).toInt(), (ch / fh).toInt(), Gravity.TOP or Gravity.START)
                surface.translationX = (-x * big.width).toFloat()
                surface.translationY = (-y * big.height).toFloat()
                surface.layoutParams = big
                return
            }
            if (cw <= 0 || ch <= 0 || w <= 0 || h <= 0) return
            val scale = minOf(cw.toFloat() / w, ch.toFloat() / h)
            surface.layoutParams = FrameLayout.LayoutParams((w * scale).toInt(), (h * scale).toInt(), Gravity.CENTER)
        }
    }

    /** The tiles side by side, as the computers' viewers lay them out: columns first, then rows. */
    private fun arrange() {
        val n = tiles.size
        if (n == 0) return
        val sw = stage.width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        val sh = stage.height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels
        val cols = Math.ceil(Math.sqrt(n.toDouble())).toInt()
        val rows = (n + cols - 1) / cols
        val (cw, ch) = sw / cols to sh / rows
        tiles.forEachIndexed { i, t ->
            t.cell.layoutParams = FrameLayout.LayoutParams(cw, ch, Gravity.TOP or Gravity.START).apply {
                leftMargin = (i % cols) * cw
                topMargin = (i / cols) * ch
            }
            t.frame.background = if (n > 1 && t.slot == focused) {
                android.graphics.drawable.GradientDrawable().apply { setStroke(maxOf(2, (3 * resources.displayMetrics.density).toInt()), Color.rgb(0x15, 0xC9, 0x8F)) }
            } else {
                null
            }
            t.fit()
        }
    }

    /** The remote (and the sound) go to this computer's tile. */
    private fun setFocus(slot: Int) {
        if (slot != focused) {
            sound?.stop()
            sound = null
        }
        focused = slot
        if (slot != 0) Odp.focus(handle, slot)
    }

    /** With several computers showing: hold OK to move the remote to the next one. */
    private fun focusNext() {
        if (tiles.size < 2) return
        val i = tiles.indexOfFirst { it.slot == focused }
        setFocus(tiles[(i + 1) % tiles.size].slot)
        arrange()
    }

    /** The room's code in its corner: a meeting room, with a computer showing. */
    private fun showCode() {
        val p = pin
        code.visibility = if (room && showing && p != null) View.VISIBLE else View.GONE
        if (p != null) code.text = "Room code  ${p.take(3)} ${p.drop(3)}"
    }

    /** A tablet or phone: no remote, so taps and touches do what OK does on a TV, and fingers and a pen go back. */
    private val touchDevice by lazy { !packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK) }

    private val gestures by lazy {
        android.view.GestureDetector(this, object : android.view.GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: android.view.MotionEvent) = true
            override fun onSingleTapUp(e: android.view.MotionEvent): Boolean {
                Odp.pairing(handle, true)
                return true
            }
            override fun onLongPress(e: android.view.MotionEvent) = openSettings()
        })
    }

    /** Where a tile's picture is on the screen (left, top, width, height). */
    private fun pictureOf(t: Tile): IntArray {
        val at = IntArray(2)
        t.surface.getLocationOnScreen(at)
        return intArrayOf(at[0], at[1], maxOf(1, (t.surface.width * t.surface.scaleX).toInt()), maxOf(1, (t.surface.height * t.surface.scaleY).toInt()))
    }

    private fun norm(v: Float, at: Int, n: Int) = (((v - at) / n).coerceIn(0f, 1f) * 65535).toInt()

    override fun onTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (!showing) return gestures.onTouchEvent(ev) || super.onTouchEvent(ev)
        if (heldAtTop(ev)) return true
        // A finger on another computer's tile gives it the keyboard and the touch.
        if (ev.actionMasked == android.view.MotionEvent.ACTION_DOWN && tiles.size > 1) {
            tiles.firstOrNull { t -> pictureOf(t).let { r -> ev.rawX >= r[0] && ev.rawX < r[0] + r[2] && ev.rawY >= r[1] && ev.rawY < r[1] + r[3] } }?.let { t ->
                if (t.slot != focused) {
                    setFocus(t.slot)
                    arrange()
                }
            }
        }
        val tile = bySlot[focused] ?: return true
        val r = pictureOf(tile)
        // The view's coordinates are the window's; the screen's offset makes them the screen's.
        val (ox, oy) = ev.rawX - ev.x to ev.rawY - ev.y
        val tool = ev.getToolType(0)
        if (tool == android.view.MotionEvent.TOOL_TYPE_STYLUS || tool == android.view.MotionEvent.TOOL_TYPE_ERASER) {
            sendPen(ev, ox, oy, r)
            return true
        }
        val n = ev.pointerCount
        val ids = IntArray(n)
        val xs = IntArray(n)
        val ys = IntArray(n)
        val states = IntArray(n)
        for (i in 0 until n) {
            ids[i] = ev.getPointerId(i) and 0xFF
            xs[i] = norm(ev.getX(i) + ox, r[0], r[2])
            ys[i] = norm(ev.getY(i) + oy, r[1], r[3])
            states[i] = when {
                i == ev.actionIndex && (ev.actionMasked == android.view.MotionEvent.ACTION_DOWN || ev.actionMasked == android.view.MotionEvent.ACTION_POINTER_DOWN) -> 0
                ev.actionMasked == android.view.MotionEvent.ACTION_CANCEL -> 2
                i == ev.actionIndex && (ev.actionMasked == android.view.MotionEvent.ACTION_UP || ev.actionMasked == android.view.MotionEvent.ACTION_POINTER_UP) -> 2
                else -> 1
            }
        }
        Odp.touch(handle, ids, xs, ys, states)
        return true
    }

    /** A finger held at the middle of the top edge brings this screen's panel; until then it goes to the computer. */
    private fun heldAtTop(ev: android.view.MotionEvent): Boolean {
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> {
                taken = false
                main.removeCallbacks(topHeld)
                val (w, h) = stage.width to stage.height
                if (ev.y < h / 12f && ev.x > w / 4f && ev.x < w * 3 / 4f) {
                    held = ev.x to ev.y
                    main.postDelayed(topHeld, 600)
                }
            }
            android.view.MotionEvent.ACTION_MOVE -> if (kotlin.math.hypot(ev.x - held.first, ev.y - held.second) > 12 * resources.displayMetrics.density) main.removeCallbacks(topHeld)
            else -> main.removeCallbacks(topHeld)
        }
        return taken
    }

    /** The keys held at the computer now. */
    private val down = mutableSetOf<Int>()

    private var held = 0f to 0f
    private var taken = false
    private val topHeld = Runnable {
        val r = pictureOf(bySlot[focused] ?: return@Runnable)
        // The computer's finger comes up: the rest of this touch is the panel's.
        Odp.touch(handle, intArrayOf(0), intArrayOf(norm(held.first, r[0], r[2])), intArrayOf(norm(held.second, r[1], r[3])), intArrayOf(2))
        taken = true
        openHere()
    }

    /** A stylus hovering over the screen. */
    override fun onGenericMotionEvent(ev: android.view.MotionEvent): Boolean {
        if (showing && Odp.controllersTaken(handle) && Pads.motion(handle, ev)) return true
        val tool = ev.getToolType(0)
        if (showing && (tool == android.view.MotionEvent.TOOL_TYPE_STYLUS || tool == android.view.MotionEvent.TOOL_TYPE_ERASER) && ev.isFromSource(android.view.InputDevice.SOURCE_STYLUS)) {
            val tile = bySlot[focused] ?: return true
            sendPen(ev, ev.rawX - ev.x, ev.rawY - ev.y, pictureOf(tile))
            return true
        }
        return super.onGenericMotionEvent(ev)
    }

    private fun sendPen(ev: android.view.MotionEvent, ox: Float, oy: Float, r: IntArray) {
        val a = ev.actionMasked
        val leaving = a == android.view.MotionEvent.ACTION_HOVER_EXIT
        val tip = a == android.view.MotionEvent.ACTION_DOWN || a == android.view.MotionEvent.ACTION_MOVE
        var flags = if (leaving) 0 else 1
        if (tip) flags = flags or 2
        if (ev.buttonState and (android.view.MotionEvent.BUTTON_STYLUS_PRIMARY or android.view.MotionEvent.BUTTON_SECONDARY) != 0) flags = flags or 4
        if (ev.getToolType(0) == android.view.MotionEvent.TOOL_TYPE_ERASER) flags = flags or 8
        val pressure = if (tip) (ev.pressure.coerceIn(0f, 1f) * 65535).toInt() else 0
        Odp.pen(handle, norm(ev.x + ox, r[0], r[2]), norm(ev.y + oy, r[1], r[3]), pressure, flags)
    }

    private fun isOk(code: Int) = code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER

    // Any key or touch wakes a dimmed resting screen (against burn-in, it dims after a quiet spell).
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (::waiting.isInitialized) waiting.wake()
        // The settings, while open, have the remote.
        if (::panel.isInitialized && panel.open && panel.key(event)) return true
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean {
        if (::waiting.isInitialized) waiting.wake()
        return super.dispatchTouchEvent(ev)
    }

    override fun onKeyDown(code: Int, event: KeyEvent): Boolean {
        // A game controller, to a computer that takes controllers: as a controller, not keys.
        if (showing && Odp.controllersTaken(handle) && Pads.key(handle, event)) return true
        // OK, when nothing shows, opens pairing (a PIN on screen) when it's let go; held, it makes this screen a
        // meeting room's, or not. With several computers showing, held, it moves the remote to the next one (let go
        // at once, it goes to the computer as usual).
        if (isOk(code) && (!showing || tiles.size > 1)) {
            if (event.repeatCount == 0) event.startTracking()
            return true
        }
        // Back held brings this screen's panel over the picture; pressed, it goes to the computer as usual. Menu and Settings, where a remote has them, bring it too.
        if (showing && (code == KeyEvent.KEYCODE_MENU || code == KeyEvent.KEYCODE_SETTINGS)) {
            if (event.repeatCount == 0) openHere()
            return true
        }
        if (code == KeyEvent.KEYCODE_BACK && showing) {
            if (event.repeatCount == 0) event.startTracking()
            return true
        }
        // At rest, Down (or Menu) opens this screen's settings: its name, meeting room.
        if (!showing && (code == KeyEvent.KEYCODE_DPAD_DOWN || code == KeyEvent.KEYCODE_MENU || code == KeyEvent.KEYCODE_SETTINGS)) {
            openSettings()
            return true
        }
        if (!showing) return super.onKeyDown(code, event)
        // A keyboard: Ctrl+Alt+Home brings this screen's panel, as in Omninput on a computer.
        if (code == KeyEvent.KEYCODE_MOVE_HOME && event.isCtrlPressed && event.isAltPressed) {
            openHere()
            return true
        }
        val usage = Keys.usage(code) ?: return super.onKeyDown(code, event)
        down += usage
        Odp.key(handle, usage, true, Keys.modifiers(event))
        return true
    }

    private fun hosts() = runCatching { JSONObject(Odp.info(handle)).getJSONArray("hosts") }.getOrNull()

    /** The settings' list (omninput-screen SCREENS.md): rename, meeting room, Kiosk mode (Android's own), forget the
     *  computers paired here (once one is), about, close. `at` chooses a line by its words. */
    private fun openSettings(at: String? = null) {
        if (handle == 0L || showing) return
        val roomItem = if (room) "Stop being a meeting room's screen" else "Make this a meeting room's screen"
        val items = mutableListOf<Pair<String, () -> Unit>>("Rename this screen…" to { askName() }, roomItem to { setRoom(!room); openSettings(roomLine()) })
        // Kiosk mode (a stick or box that should show only this): on, off, or how to make it possible.
        items += Kiosk.item(this) to {
            if (Kiosk.owner(this)) {
                Kiosk.set(this, !Kiosk.on(this))
                openSettings(Kiosk.item(this))
            } else {
                val line = Kiosk.item(this)
                panel.show(Panel.Page("Kiosk mode", Kiosk.HOW, listOf("Back"), 0, "Back goes back"), { openSettings(line) }, { openSettings(line) })
            }
        }
        // Forgetting is offered once a computer is paired here (a screen given away or moved to another place).
        val hosts = hosts()
        if ((hosts?.length() ?: 0) > 0) items += FORGET to { askForget(hosts!!) }
        items += "About this screen" to { about() }
        items += "Close" to { panel.close() }
        val chosen = at?.let { a -> items.indexOfFirst { it.first == a } }?.takeIf { it >= 0 } ?: 0
        panel.show(Panel.Page("This screen", null, items.map { it.first }, chosen, if (touchDevice) "Tap a line · tap outside to close" else "OK chooses · Back closes"),
            { i -> items[i].second() }, { panel.close() })
    }

    /**
     * This screen's panel over a computer's picture (SCREENS.md, "The panel over a picture"): its sound's timing, in step
     * with other screens or not (when others show the same), and stop. It is about the computer the remote controls.
     */
    private fun openHere(line: Int? = null) {
        val slot = focused
        val tile = bySlot[slot] ?: return
        hint.visibility = View.GONE
        val t = runCatching { JSONObject(Odp.timing(handle, slot)) }.getOrNull() ?: return
        val later = t.optInt("later_ms")
        val inStep = !t.optBoolean("live")
        val items = mutableListOf<Pair<String, () -> Unit>>(Timing.line(later) to { Odp.setLater(handle, slot, 0); openHere(0) })
        if (t.optBoolean("grouped")) items += "In step with other screens: ${if (inStep) "on" else "off"}" to { Odp.setInStep(handle, slot, !inStep); openHere(1) }
        items += "Stop showing ${tile.host}" to { panel.close(); Odp.end(handle, slot) }
        items += "Close" to { panel.close() }
        // Keys held as it opens (Ctrl and Alt of Ctrl+Alt+Home) come up at the computer: their own ups are the panel's.
        down.forEach { Odp.key(handle, it, false, 0) }
        down.clear()
        // A meeting room: on Stop, so the next press sends the presenter away.
        val at = line ?: if (room) items.size - 2 else 0
        panel.show(Panel.Page("This screen", null, items.map { it.first }, at, if (touchDevice) "Tap a line · tap outside to close" else "◀ ▶ change · OK chooses · Back closes"),
            { i -> items[i].second() }, { panel.close() }, over = true) { i, way ->
            if (i == 0) {
                Odp.setLater(handle, slot, later + way * Timing.STEP)
                openHere(0)
            } else if (i == 1 && t.optBoolean("grouped")) items[1].second()
        }
    }

    private fun roomLine() = if (room) "Stop being a meeting room's screen" else "Make this a meeting room's screen"

    /** About this screen: its name, address and version. */
    private fun about() {
        val name = runCatching { JSONObject(Odp.info(handle)).getString("name") }.getOrDefault("")
        val version = runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull() ?: "?"
        val lines = listOf("Name: $name", "Address: ${address()}", "Omninput Screen $version", "Back")
        panel.show(Panel.Page("About this screen", null, lines, lines.size - 1, "OK chooses · Back goes back"),
            { openSettings("About this screen") }, { openSettings("About this screen") })
    }

    /** Forgets every computer paired here, once confirmed (Cancel first): each needs a PIN to show here again. */
    private fun askForget(hosts: org.json.JSONArray) {
        val n = hosts.length()
        panel.show(Panel.Page(if (n == 1) "Forget the computer paired here?" else "Forget the $n computers paired here?",
            "To show here again, each needs the PIN this screen shows.", listOf("Forget", "Cancel"), 1, "OK chooses · Back goes back"),
            { i ->
                if (i == 0) {
                    for (j in 0 until n) Odp.forget(handle, hosts.getJSONObject(j).getString("id"))
                    panel.close()
                } else openSettings(FORGET)
            }, { openSettings(FORGET) })
    }

    private fun askName() {
        val current = runCatching { JSONObject(Odp.info(handle)).getString("name") }.getOrDefault("")
        panel.ask("Rename this screen", "Computers list it by this name. Leave it empty for the device's own name.", current,
            { typed -> Odp.rename(handle, typed); openSettings("Rename this screen…") }, { openSettings("Rename this screen…") })
    }

    override fun onKeyLongPress(code: Int, event: KeyEvent): Boolean {
        // At rest, holding OK opens this screen's settings, as on every screen app (SCREENS.md); meeting room is a line there.
        if (isOk(code) && !showing) {
            if (!panel.open) openSettings()
            return true
        }
        if (isOk(code) && tiles.size > 1) {
            focusNext()
            return true
        }
        if (code == KeyEvent.KEYCODE_BACK && showing) {
            openHere()
            return true
        }
        return super.onKeyLongPress(code, event)
    }

    override fun onKeyUp(code: Int, event: KeyEvent): Boolean {
        if (showing && Odp.controllersTaken(handle) && Pads.key(handle, event)) return true
        if (isOk(code) && (!showing || tiles.size > 1)) {
            if (event.isTracking && !event.isCanceled && !event.isLongPress) {
                if (!showing) {
                    Odp.pairing(handle, true)
                } else {
                    val usage = Keys.usage(code)
                    if (usage != null) {
                        Odp.key(handle, usage, true, Keys.modifiers(event))
                        Odp.key(handle, usage, false, Keys.modifiers(event))
                    }
                }
            }
            return true
        }
        if (code == KeyEvent.KEYCODE_BACK && showing) {
            if (event.isTracking && !event.isCanceled && !event.isLongPress) {
                Keys.usage(code)?.let { u ->
                    Odp.key(handle, u, true, 0)
                    Odp.key(handle, u, false, 0)
                }
            }
            return true
        }
        if (!showing) return super.onKeyUp(code, event)
        val usage = Keys.usage(code) ?: return super.onKeyUp(code, event)
        down -= usage
        Odp.key(handle, usage, false, Keys.modifiers(event))
        return true
    }
}
