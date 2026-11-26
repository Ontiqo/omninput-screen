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
            setAttribute("v", "0.1")
            setAttribute("fp", fingerprint)
            setAttribute("name", name)
            setAttribute("role", "receiver")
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

class MainActivity : Activity(), OdpListener {
    private val main = Handler(Looper.getMainLooper())
    private var handle = 0L
    private lateinit var surface: SurfaceView
    private lateinit var waiting: LinearLayout
    private lateinit var nameText: TextView
    private lateinit var howText: TextView
    private lateinit var pinText: TextView
    private var surfaceReady = false
    @Volatile private var decoder: Decoder? = null
    @Volatile private var sound: Sound? = null
    private var showing: String? = null
    private var pending: Pair<Int, Int>? = null
    private var port = 0
    private var fingerprint = ""

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        surface = SurfaceView(this)
        surface.holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(h: SurfaceHolder) { surfaceReady = true; pending?.let { startDecoder(it.first, it.second) } }
            override fun surfaceChanged(h: SurfaceHolder, f: Int, w: Int, hh: Int) {}
            override fun surfaceDestroyed(h: SurfaceHolder) { surfaceReady = false; stopDecoder() }
        })
        root.addView(surface, FrameLayout.LayoutParams(-1, -1))
        waiting = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.rgb(0x1F, 0x2A, 0x44))
        }
        nameText = text(44f, true)
        howText = text(22f, false)
        pinText = text(72f, true).apply { setPadding(0, 40, 0, 0) }
        waiting.addView(nameText)
        waiting.addView(howText)
        waiting.addView(pinText)
        root.addView(waiting, FrameLayout.LayoutParams(-1, -1))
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
            if (howText.text.isNullOrEmpty()) howText.text = "Couldn't start listening for computers."
            return
        }
        val info = JSONObject(Odp.info(handle))
        port = info.getInt("port")
        fingerprint = info.getString("fingerprint")
        nameText.text = info.getString("name")
        advertise(info.getString("name"))
        showWaiting(null)
    }

    /** Computers on the network find this screen (odp L0: DNS-SD `_odp-receiver._tcp`) for Add a screen. */
    private fun advertise(name: String) {
        Receiver.advertise(applicationContext, name, port, fingerprint)
    }

    override fun onDestroy() {
        if (Receiver.screen === this) Receiver.screen = null
        super.onDestroy()
    }

    private fun text(size: Float, bold: Boolean) = TextView(this).apply {
        setTextColor(Color.WHITE)
        textSize = size
        gravity = Gravity.CENTER
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    /** What this screen can do, for the host (`hello.caps`). */
    private fun caps(): JSONObject {
        val dm = resources.displayMetrics
        // The largest picture this device's H.264 decoder takes (a 1080p box says so; at most 4K).
        val decoder = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && it.supportedTypes.any { t -> t.equals("video/avc", true) } }
            .mapNotNull { runCatching { it.getCapabilitiesForType("video/avc").videoCapabilities }.getOrNull() }
            .maxByOrNull { it.supportedWidths.upper.toLong() * it.supportedHeights.upper }
        val maxW = minOf(decoder?.supportedWidths?.upper ?: 1920, 3840)
        val maxH = minOf(decoder?.supportedHeights?.upper ?: 1080, 2160)
        val cinema = JSONArray()
        val widevine = UUID(-0x121074568629b532L, -0x5c37d8232ae2de13L)
        if (MediaDrm.isCryptoSchemeSupported(widevine)) cinema.put("widevine")
        return JSONObject()
            .put("decode", JSONArray().put(JSONObject().put("codec", "h264").put("max_w", maxW).put("max_h", maxH).put("max_fps", 60).put("hw", true)))
            .put("display", JSONObject().put("w", dm.widthPixels).put("h", dm.heightPixels).put("refresh", JSONArray().put(refreshRate())))
            .put("audio_channels", 2)
            .put("keyboard", true)
            .put("pointer", false)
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
        howText.text = "On the computer: Omninput, Screens, Add a screen, at ${address()}.\n" +
            if (pin == null) "Press OK on the remote to show a PIN." else "Type this PIN there:"
        pinText.text = pin?.let { "${it.take(3)} ${it.drop(3)}" } ?: ""
        pinText.visibility = if (pin == null) View.GONE else View.VISIBLE
    }

    override fun onEvent(json: String, data: ByteArray?) {
        val e = JSONObject(json)
        when (e.getString("t")) {
            // Frames go straight to the decoder (off the main thread).
            "frame" -> decoder?.push(data ?: return, e.getLong("show_at_us"), e.getLong("captured_us"), e.getBoolean("key"))
            // The cast's sound, when the computer sends it (this screen says it plays two channels).
            "audio" -> (sound ?: Sound().also { sound = it }).push(data ?: return, e.getLong("play_at_us"))
            else -> main.post { handle(e) }
        }
    }

    private fun handle(e: JSONObject) {
        when (e.getString("t")) {
            "pin" -> if (showing == null) showWaiting(e.optString("pin").takeIf { !e.isNull("pin") })
            "paired" -> if (showing == null) showWaiting(null)
            // Before it starts, the reason it couldn't.
            "problem" -> if (handle == 0L) howText.text = "Couldn't start listening for computers: ${e.optString("text")}."
            "started" -> {
                // A cast shows even when another app is in front (a film from Cinema, the home screen).
                startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
                showing = e.getString("host")
                waiting.visibility = View.GONE
                startDecoder(e.getInt("w"), e.getInt("h"))
            }
            "stopped" -> {
                showing = null
                stopDecoder()
                sound?.stop()
                sound = null
                showWaiting(null)
            }
            "renamed" -> {
                nameText.text = e.getString("name")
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

    /** The picture keeps the cast's shape: the largest w:h box that fits, centred (black bars around it). */
    private fun fit(w: Int, h: Int) {
        val root = surface.parent as View
        val (rw, rh) = root.width to root.height
        if (rw == 0 || rh == 0 || w <= 0 || h <= 0) return
        val scale = minOf(rw.toFloat() / w, rh.toFloat() / h)
        surface.layoutParams = FrameLayout.LayoutParams((w * scale).toInt(), (h * scale).toInt(), Gravity.CENTER)
    }

    private fun startDecoder(w: Int, h: Int) {
        stopDecoder()
        fit(w, h)
        if (!surfaceReady) { pending = w to h; return }
        pending = null
        decoder = try {
            Decoder(surface.holder.surface, w, h, failed = { Odp.decoderFailed(handle) }, measured = { Odp.latency(handle, it) }, sized = { vw, vh -> main.post { fit(vw, vh) } })
        } catch (e: Exception) {
            null
        }
        // The decoder starts on a key frame.
        Odp.decoderFailed(handle)
    }

    private fun stopDecoder() {
        decoder?.stop()
        decoder = null
    }

    override fun onKeyDown(code: Int, event: KeyEvent): Boolean {
        if (showing == null) {
            // OK on the remote opens pairing (a PIN on screen).
            if (code == KeyEvent.KEYCODE_DPAD_CENTER || code == KeyEvent.KEYCODE_ENTER) {
                Odp.pairing(handle, true)
                return true
            }
            return super.onKeyDown(code, event)
        }
        val usage = Keys.usage(code) ?: return super.onKeyDown(code, event)
        Odp.key(handle, usage, true, Keys.modifiers(event))
        return true
    }

    override fun onKeyUp(code: Int, event: KeyEvent): Boolean {
        if (showing == null) return super.onKeyUp(code, event)
        val usage = Keys.usage(code) ?: return super.onKeyUp(code, event)
        Odp.key(handle, usage, false, Keys.modifiers(event))
        return true
    }
}
