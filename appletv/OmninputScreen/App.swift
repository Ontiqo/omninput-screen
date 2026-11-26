import AVFoundation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ScreenController()
        window?.makeKeyAndVisible()
        return true
    }
}

func nowUs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000_000) }

/// The screen: says how to cast here while nothing shows, shows a computer's screen while it casts, and sends the
/// remote's buttons (and a keyboard's keys) back to it.
final class ScreenController: UIViewController {
    private var receiver: OpaquePointer?
    private let video = AVSampleBufferDisplayLayer()
    private let h264 = H264()
    private let waiting = Resting()
    private var showing: String?
    /// A screen of a wall: the part of the picture it shows (fractions), or nil for all of it.
    private var region: CGRect?
    private var sound: Sound?
    private var port = 0
    private var delays: [Int64] = []
    private var reported = Date()
    /// Frames go to the layer in order, off the main thread.
    private let frames = DispatchQueue(label: "frames")

    override func viewDidLoad() {
        super.viewDidLoad()
        // Swipes on the remote's touch surface as arrow keys (clicks come as presses).
        for (dir, key) in [(UISwipeGestureRecognizer.Direction.up, UInt16(0x52)), (.down, 0x51), (.left, 0x50), (.right, 0x4F)] {
            let g = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            g.direction = dir
            g.name = String(key)
            view.addGestureRecognizer(g)
        }
        view.backgroundColor = .black
        video.videoGravity = .resizeAspect
        // The layer's clock is this computer's, in microseconds since 1970, so frames show at their time.
        var timebase: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(value: nowUs(), timescale: 1_000_000))
            CMTimebaseSetRate(timebase, rate: 1)
            video.controlTimebase = timebase
        }
        view.layer.addSublayer(video)

        view.addSubview(waiting)
        start()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A wall's part: the picture made as much larger as the part is smaller, moved so the part fills the screen
        // (the view clips the rest); otherwise all of it, fitted.
        if let r = region {
            let b = view.bounds
            let w = b.width / r.width, h = b.height / r.height
            video.frame = CGRect(x: -r.minX * w, y: -r.minY * h, width: w, height: h)
            video.videoGravity = .resize
        } else {
            video.frame = view.bounds
            video.videoGravity = .resizeAspect
        }
        view.layer.masksToBounds = true
        waiting.frame = view.bounds
    }

    private func start() {
        // tvOS lets apps write only to Caches (which it may clear), so the receiver's files (its key, paired computers,
        // name) are kept there and copied into the app's settings, which last.
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("odp").path
        restoreFiles(dir)
        filesDir = dir
        let size = UIScreen.main.nativeBounds.size
        // An Apple TV HD (1080p, A8) decodes up to 1080p; the 4K models up to 4K.
        let uhd = max(size.width, size.height) > 1920
        let caps: [String: Any] = [
            "decode": [["codec": "h264", "max_w": uhd ? 3840 : 1920, "max_h": uhd ? 2160 : 1080, "max_fps": 60, "hw": true]],
            "display": ["w": Int(size.width), "h": Int(size.height), "refresh": [UIScreen.main.maximumFramesPerSecond]],
            "audio_channels": 2,
            "keyboard": true, "pointer": false,
            "cinema": ["fairplay"],
        ]
        let capsJson = String(data: (try? JSONSerialization.data(withJSONObject: caps)) ?? Data(), encoding: .utf8) ?? "{}"
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        receiver = odp_receiver_start(dir, UIDevice.current.name, capsJson, true, { ctx, event, data, len in
            guard let ctx, let event else { return }
            let me = Unmanaged<ScreenController>.fromOpaque(ctx).takeUnretainedValue()
            let json = (try? JSONSerialization.jsonObject(with: Data(bytes: event, count: strlen(event)))) as? [String: Any] ?? [:]
            let bytes = data.map { Data(bytes: $0, count: len) }
            me.event(json, bytes)
        }, ctx)
        guard let receiver, let raw = odp_receiver_info(receiver) else {
            waiting.showProblem("Couldn't start listening for computers.")
            return
        }
        keepFiles()
        let info = (try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8))) as? [String: Any] ?? [:]
        odp_receiver_free_string(raw)
        port = info["port"] as? Int ?? 0
        fingerprint = info["fingerprint"] as? String ?? ""
        waiting.setName(info["name"] as? String ?? "Apple TV")
        advertise(info["name"] as? String ?? "Apple TV")
        showWaiting(pin: nil)
        if UserDefaults.standard.bool(forKey: "room") { setRoom(true) }
        // Where the sound comes out (TV, soundbar, AirPlay or Bluetooth speakers): the computer tunes again on a change.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reportOutput()
        }
        // Checks in the simulator (it draws nothing headless): `-OpenPairing` opens pairing at launch and logs the PIN.
        if CommandLine.arguments.contains("-OpenPairing") { odp_receiver_pairing(receiver, true) }
    }

    private var fingerprint = ""
    private var filesDir = ""

    private func restoreFiles(_ dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let kept = UserDefaults.standard.dictionary(forKey: "odp.files") as? [String: Data] ?? [:]
        for (name, data) in kept where !FileManager.default.fileExists(atPath: dir + "/" + name) {
            FileManager.default.createFile(atPath: dir + "/" + name, contents: data)
        }
    }

    /// Copies the receiver's files into the app's settings (after it starts, pairs or is renamed).
    private func keepFiles() {
        guard !filesDir.isEmpty, let names = try? FileManager.default.contentsOfDirectory(atPath: filesDir) else { return }
        var kept: [String: Data] = [:]
        for name in names { kept[name] = FileManager.default.contents(atPath: filesDir + "/" + name) }
        UserDefaults.standard.set(kept, forKey: "odp.files")
    }
    private var service: NetService?

    /// Computers on the network find this screen (odp L0: DNS-SD `_odp-receiver._tcp`) for Add a screen.
    private func advertise(_ name: String) {
        service?.stop()
        let s = NetService(domain: "local.", type: "_odp-receiver._tcp.", name: name, port: Int32(port))
        let txt = ["v": "0.1", "fp": fingerprint, "name": name, "role": "receiver"].mapValues { Data($0.utf8) }
        s.setTXTRecord(NetService.data(fromTXTRecord: txt))
        s.publish()
        service = s
    }

    private func showWaiting(pin: String?) {
        waiting.isHidden = false
        waiting.show(pin: pin, address: "\(address()):\(port)")
    }

    /// This Apple TV's IPv4 address (Ethernet or Wi-Fi).
    private func address() -> String {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return "?" }
        defer { freeifaddrs(first) }
        var found: [String: String] = [:]
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            found[String(cString: p.pointee.ifa_name)] = String(cString: host)
        }
        return found["en0"] ?? found["en1"] ?? found.first { $0.key != "lo0" }?.value ?? "?"
    }

    private func event(_ e: [String: Any], _ data: Data?) {
        guard let t = e["t"] as? String else { return }
        if t == "audio", let data {
            let at = e["play_at_us"] as? Int64 ?? 0
            DispatchQueue.main.async {
                if self.sound == nil { self.sound = Sound() }
                self.sound?.push(data, playAtUs: at)
            }
            return
        }
        if t == "frame", let data {
            let showAt = e["show_at_us"] as? Int64 ?? 0
            let captured = e["captured_us"] as? Int64 ?? 0
            frames.async { self.enqueue(data, showAt: showAt, captured: captured) }
            return
        }
        DispatchQueue.main.async { self.handle(t, e) }
    }

    private func enqueue(_ au: Data, showAt: Int64, captured: Int64) {
        if video.status == .failed {
            video.flush()
            odp_receiver_decoder_failed(receiver)
        }
        guard let sb = h264.sample(au, ptsUs: showAt > 0 ? showAt : nowUs(), immediately: showAt == 0) else { return }
        video.enqueue(sb)
        // Every 5 s, the median delay from capture to the display layer (odp sync.latency).
        if captured > 0 {
            delays.append(nowUs() - captured)
            if delays.count > 300 { delays.removeFirst(150) }
            if Date().timeIntervalSince(reported) >= 5, delays.count >= 10 {
                odp_receiver_latency(receiver, delays.sorted()[delays.count / 2])
                reported = Date()
            }
        }
    }

    private func handle(_ t: String, _ e: [String: Any]) {
        switch t {
        case "pin":
            if CommandLine.arguments.contains("-OpenPairing"), let pin = e["pin"] as? String { NSLog("odp pin %@", pin) }
            if showing == nil { showWaiting(pin: e["pin"] as? String) }
        case "paired":
            keepFiles()
            if showing == nil { showWaiting(pin: nil) }
        case "problem":
            // Before it starts, the reason it couldn't.
            if receiver == nil, let text = e["text"] as? String { waiting.showProblem("Couldn't start listening for computers: \(text).") }
        case "started":
            showing = e["host"] as? String
            waiting.isHidden = true
            // A screen of a wall: only its part of the picture (each 0..65535), enlarged to fill the screen.
            if let r = e["region"] as? [String: Any], let x = r["x"] as? Double, let y = r["y"] as? Double, let w = r["w"] as? Double, let h = r["h"] as? Double, w > 0, h > 0 {
                region = CGRect(x: x / 65535, y: y / 65535, width: w / 65535, height: h / 65535)
            } else {
                region = nil
            }
            view.setNeedsLayout()
            reportOutput()
            frames.async { self.video.flush() }
            // The first frame decoded is a key frame.
            odp_receiver_decoder_failed(receiver)
        case "stopped":
            showing = nil
            sound?.stop()
            sound = nil
            frames.async { self.video.flushAndRemoveImage() }
            showWaiting(pin: nil)
        case "renamed":
            waiting.setName(e["name"] as? String ?? "Apple TV")
            if showing == nil { showWaiting(pin: nil) }
            keepFiles()
            advertise(e["name"] as? String ?? "Apple TV")
        case "cinema.open":
            // Cinema: the title plays in the service's own app here, through its link, where the app takes one.
            guard let url = (e["url"] as? String).flatMap(URL.init(string:)) else { return }
            UIApplication.shared.open(url) { ok in
                odp_receiver_cinema_status(self.receiver, 0, ok, ok ? nil : "unavailable")
            }
        default: break
        }
    }

    // MARK: - the remote and keyboards

    /// The remote's buttons as keys (HID usages); a keyboard's keys as they are.
    private func usage(_ press: UIPress) -> UInt16? {
        if let key = press.key { return UInt16(key.keyCode.rawValue) }
        switch press.type {
        case .upArrow: return 0x52
        case .downArrow: return 0x51
        case .leftArrow: return 0x50
        case .rightArrow: return 0x4F
        case .select: return 0x28
        case .menu: return 0x29
        case .playPause: return 0x2C
        default: return nil
        }
    }

    private func modifiers(_ press: UIPress) -> UInt8 {
        guard let f = press.key?.modifierFlags else { return 0 }
        return (f.contains(.control) ? 1 : 0) | (f.contains(.shift) ? 2 : 0) | (f.contains(.alternate) ? 4 : 0) | (f.contains(.command) ? 8 : 0)
    }

    @objc private func swiped(_ g: UISwipeGestureRecognizer) {
        if CommandLine.arguments.contains("-OpenPairing") { NSLog("odp swipe %@ showing=%@", g.name ?? "", showing ?? "-") }
        guard showing != nil, let key = g.name.flatMap({ UInt16($0) }) else { return }
        odp_receiver_key(receiver, key, true, 0)
        odp_receiver_key(receiver, key, false, 0)
    }

    /// The centre button, pressed while nothing shows: a short press opens pairing, holding it makes this screen a
    /// meeting room's (or not).
    private var selectHeld: DispatchWorkItem?
    private var selectWasHold = false
    /// A meeting room's screen (kept in the app's settings).
    private var room = false

    /// Tells the computer where this screen's sound comes out (odp sync.output).
    func reportOutput() {
        guard let receiver else { return }
        let session = AVAudioSession.sharedInstance()
        guard let out = session.currentRoute.outputs.first else { return }
        let kind: String
        switch out.portType {
        case .HDMI: kind = "hdmi"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: kind = "bluetooth"
        case .airPlay: kind = "airplay"
        case .usbAudio: kind = "usb"
        case .headphones: kind = "headphones"
        default: kind = "speaker"
        }
        odp_receiver_output(receiver, "\(out.portType.rawValue):\(out.portName)", kind, Int64(session.outputLatency * 1_000_000))
    }

    func setRoom(_ on: Bool) {
        room = on
        UserDefaults.standard.set(on, forKey: "room")
        odp_receiver_room(receiver, on)
        waiting.setRoom(on)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if CommandLine.arguments.contains("-OpenPairing") { NSLog("odp press %@ showing=%@", presses.map { "\($0.type.rawValue)" }.joined(separator: ","), showing ?? "-") }
        guard showing != nil else {
            // Nothing showing: the centre button opens pairing (held: a meeting room); Menu leaves the app as usual.
            if presses.contains(where: { $0.type == .select }) {
                selectWasHold = false
                let hold = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.selectWasHold = true
                    self.setRoom(!self.room)
                }
                selectHeld = hold
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: hold)
                return
            }
            super.pressesBegan(presses, with: event)
            return
        }
        for p in presses { if let u = usage(p) { odp_receiver_key(receiver, u, true, modifiers(p)) } }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard showing != nil else {
            if presses.contains(where: { $0.type == .select }) {
                selectHeld?.cancel()
                selectHeld = nil
                if !selectWasHold { odp_receiver_pairing(receiver, true) }
                return
            }
            super.pressesEnded(presses, with: event)
            return
        }
        for p in presses { if let u = usage(p) { odp_receiver_key(receiver, u, false, modifiers(p)) } }
    }
}
