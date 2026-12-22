// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation
import GameController
import UIKit
import VideoToolbox

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    // The window belongs to the scene (SceneDelegate): apps built with the iOS and tvOS 27 SDKs must use scenes, or
    // UIKit stops them at launch.
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Screen", sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// The app's one scene: a full-screen window with the screen's controller.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ScreenController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

func nowUs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000_000) }

/// Check runs (`-OpenPairing`): a line to the system log and to odp-check.log in the app's temporary folder (readable
/// where a sandboxed Mac app's output isn't).
func checkLog(_ line: String) {
    guard CommandLine.arguments.contains("-OpenPairing") else { return }
    NSLog("%@", line)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("odp-check.log")
    let data = Data((line + "\n").utf8)
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(data)
        try? h.close()
    } else {
        try? data.write(to: url)
    }
}

/// One computer showing here (a receiver slot): its own display layer in its tile of the screen. The picture keeps
/// its shape (fitted), or on a screen of a wall its part (`region`, fractions) fills the tile, the rest clipped.
final class Tile {
    let slot: UInt32
    let view = UIView()
    let video = AVSampleBufferDisplayLayer()
    let h264 = H264()
    var region: CGRect?
    /// Its computer's name.
    var host = ""
    var delays: [Int64] = []
    var reported = Date()

    init(slot: UInt32, timebase: CMTimebase?) {
        self.slot = slot
        view.clipsToBounds = true
        video.videoGravity = .resizeAspect
        video.controlTimebase = timebase
        view.layer.addSublayer(video)
    }

    func layout() {
        let b = view.bounds
        if let r = region {
            let w = b.width / r.width, h = b.height / r.height
            video.frame = CGRect(x: -r.minX * w, y: -r.minY * h, width: w, height: h)
            video.videoGravity = .resize
        } else {
            video.frame = b
            video.videoGravity = .resizeAspect
        }
    }
}

/// The screen: says how to cast here while nothing shows, shows the computers casting here (side by side when there
/// are several), and sends the remote's buttons (and a keyboard's keys) back to the one it controls.
final class ScreenController: GCEventViewController {
    private var receiver: OpaquePointer?
    /// Game controllers, as controllers to a computer that takes them (ODP 1.1).
    private var pads: Pads?
    private let waiting = Resting()
    /// This screen's settings (Panel.swift), drawn over the resting screen.
    private let panel = Panel()
    /// The computers showing here, in the order they started.
    private var tiles: [Tile] = []
    /// The same by slot, for frames on their queue.
    private var bySlot: [UInt32: Tile] = [:]
    private let slotsLock = NSLock()
    /// The slot the remote controls and whose sound plays.
    private var focused: UInt32 = 0
    private var showing: Bool { !tiles.isEmpty }
    private let stage = UIView()
    /// A meeting room's code, kept in a corner while someone shows their screen.
    private let code = UILabel()
    /// How to bring this screen's panel over a picture, for 5 s when one starts.
    private let hint = UILabel()
    private var unhint: Timer?
    private var pin: String?
    private var timebase: CMTimebase?
    private var sound: Sound?
    private var port = 0
    /// Frames go to the layers in order, off the main thread.
    private let frames = DispatchQueue(label: "frames")

    override func viewDidLoad() {
        super.viewDidLoad()
        #if os(tvOS)
        // Swipes on the remote's touch surface as arrow keys (clicks come as presses).
        for (dir, key) in [(UISwipeGestureRecognizer.Direction.up, UInt16(0x52)), (.down, 0x51), (.left, 0x50), (.right, 0x4F)] {
            let g = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            g.direction = dir
            g.name = String(key)
            view.addGestureRecognizer(g)
        }
        #else
        // An iPad or iPhone: a tap opens pairing and touching and holding makes a meeting room's screen, while nothing
        // shows; while something does, fingers and the Pencil go to the computer (touches below).
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.cancelsTouchesInView = false
        view.addGestureRecognizer(hold)
        // The same with VoiceOver, through the resting screen's own actions.
        waiting.onActivate = { [weak self] in
            guard let self, !self.showing else { return }
            odp_receiver_pairing(self.receiver, true)
        }
        waiting.onSettings = { [weak self] in self?.openSettings() }
        view.isMultipleTouchEnabled = true
        #if targetEnvironment(macCatalyst)
        // A Mac: the mouse moving over the picture moves the computer's pointer.
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        #endif
        #endif
        view.backgroundColor = .black
        // The layers' clock is this computer's, in microseconds since 1970, so frames show at their time.
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        if let timebase {
            CMTimebaseSetTime(timebase, time: CMTime(value: nowUs(), timescale: 1_000_000))
            CMTimebaseSetRate(timebase, rate: 1)
        }
        view.addSubview(stage)
        view.addSubview(waiting)
        for badge in [code, hint] {
            badge.textColor = UIColor(red: 0xE9 / 255, green: 0xF1 / 255, blue: 0xF5 / 255, alpha: 1)
            badge.font = .systemFont(ofSize: 30, weight: .medium)
            badge.textAlignment = .center
            badge.backgroundColor = UIColor(red: 18 / 255, green: 28 / 255, blue: 37 / 255, alpha: 0.82)
            badge.layer.cornerRadius = 16
            badge.clipsToBounds = true
            badge.isHidden = true
            view.addSubview(badge)
        }
        #if os(tvOS)
        hint.text = "Hold Play/Pause for this screen's sound and stop"
        #elseif targetEnvironment(macCatalyst)
        hint.text = "Click and hold here for this screen's sound and stop"
        #else
        hint.text = "Hold a finger here for this screen's sound and stop"
        #endif
        #if os(iOS)
        hint.font = .systemFont(ofSize: 20, weight: .medium)
        hint.adjustsFontSizeToFitWidth = true
        #endif
        view.addSubview(panel)
        start()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.layer.masksToBounds = true
        stage.frame = view.bounds
        waiting.frame = view.bounds
        panel.frame = view.bounds
        arrange()
        let size = code.intrinsicContentSize
        code.frame = CGRect(x: view.bounds.width - size.width - 48 - 60, y: view.bounds.height - size.height - 24 - 60, width: size.width + 48, height: size.height + 24)
        // As large as fits a narrow phone with room round the words.
        hint.font = .systemFont(ofSize: 20, weight: .medium)
        var h = hint.intrinsicContentSize
        let most = view.bounds.width - 32 - 40
        if h.width > most, most > 0 {
            hint.font = .systemFont(ofSize: 20 * most / h.width, weight: .medium)
            h = hint.intrinsicContentSize
        }
        let w = min(h.width + 48, view.bounds.width - 32)
        hint.frame = CGRect(x: (view.bounds.width - w) / 2, y: view.safeAreaInsets.top + 16, width: w, height: h.height + 24)
    }

    /// The tiles side by side, as the computers' viewers lay them out: columns first, then rows; a thin frame round
    /// the one the remote controls when there are several.
    private func arrange() {
        let n = tiles.count
        guard n > 0 else { return }
        let cols = Int(Double(n).squareRoot().rounded(.up))
        let rows = (n + cols - 1) / cols
        let b = stage.bounds
        let (cw, ch) = (b.width / CGFloat(cols), b.height / CGFloat(rows))
        checkLog("odp tiles \(n) focused \(focused): \(tiles.map { "\($0.slot)" }.joined(separator: ","))")
        for (i, t) in tiles.enumerated() {
            t.view.frame = CGRect(x: CGFloat(i % cols) * cw, y: CGFloat(i / cols) * ch, width: cw, height: ch)
            t.view.layer.borderWidth = n > 1 && t.slot == focused ? 4 : 0
            t.view.layer.borderColor = UIColor(red: 0x15 / 255, green: 0xC9 / 255, blue: 0x8F / 255, alpha: 1).cgColor
            t.layout()
        }
    }

    /// The remote (and the sound) go to this computer's tile.
    private func setFocus(_ slot: UInt32) {
        if slot != focused {
            sound?.stop()
            sound = nil
        }
        focused = slot
        if slot != 0 { odp_receiver_focus(receiver, slot) }
    }

    /// The room's code in its corner: a meeting room, with a computer showing.
    private func showCode() {
        if let p = pin { code.text = "Room code  \(p.prefix(3)) \(p.dropFirst(3))" }
        code.isHidden = !(room && showing && pin != nil)
        view.setNeedsLayout()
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
        // HEVC where this device decodes it in hardware (Apple TV 4K, recent iPads, iPhones and Macs; not the Apple
        // TV HD): the computer then sends HEVC when it can, for the same picture in less of the network.
        var decode: [[String: Any]] = [["codec": "h264", "max_w": uhd ? 3840 : 1920, "max_h": uhd ? 2160 : 1080, "max_fps": 60, "hw": true]]
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) {
            decode.append(["codec": "hevc", "max_w": uhd ? 3840 : 1920, "max_h": uhd ? 2160 : 1080, "max_fps": 60, "hw": true])
        }
        // AV1 where the chip decodes it (iPhone 15 Pro and later, M3 Macs and iPads and later; no Apple TV yet).
        if VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) {
            decode.append(["codec": "av1", "max_w": uhd ? 3840 : 1920, "max_h": uhd ? 2160 : 1080, "max_fps": 60, "hw": true])
        }
        let caps: [String: Any] = [
            "decode": decode,
            "display": ["w": Int(size.width), "h": Int(size.height), "refresh": [UIScreen.main.maximumFramesPerSecond]],
            "audio_channels": 2,
            "keyboard": true, "pointer": false,
            "cinema": ["fairplay"],
            // Game controllers go as controllers to a computer that takes them (ODP 1.1), else as presses (keys).
            "controllers": 4,
            // Pictures it plays side by side at once (ODP 1.5): four on the 4K models, two on the others (Apple TV HD: an
            // estimate, not yet measured); more computers than that get combined into one by one of them.
            "streams": uhd ? 4 : 2,
        ]
        let capsJson = String(data: (try? JSONSerialization.data(withJSONObject: caps)) ?? Data(), encoding: .utf8) ?? "{}"
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        receiver = odp_receiver_start(dir, deviceName(), capsJson, true, { ctx, event, data, len in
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
        pads = Pads(receiver: receiver)
        // While controllers go as controllers, the system doesn't also make presses of them.
        controllerUserInteractionEnabled = true
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, let pads = self.pads else { return }
            let presses = !(self.showing && pads.taken)
            if self.controllerUserInteractionEnabled != presses { self.controllerUserInteractionEnabled = presses }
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
        // Captures of the app's own screens: `-OpenSettings` or `-OpenRename` opens that dialog once it has drawn.
        if CommandLine.arguments.contains("-OpenSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.openSettings() }
        } else if CommandLine.arguments.contains("-OpenRename") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.askName() }
        } else if CommandLine.arguments.contains("-OpenAbout") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.about() }
        }
        // `-SnapshotTo <name>`: the app's own drawing, as a PNG in its Documents folder, three seconds in (a simulator
        // with no window to draw in still renders its views).
        if let i = CommandLine.arguments.firstIndex(of: "-SnapshotTo"), i + 1 < CommandLine.arguments.count {
            let name = CommandLine.arguments[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
                let image = UIGraphicsImageRenderer(bounds: self.view.bounds).image { self.view.layer.render(in: $0.cgContext) }
                try? image.pngData()?.write(to: docs.appendingPathComponent(name))
                checkLog("odp snapshot \(name)")
            }
        }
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
        // How someone here brings up the PIN (odp 1.3): the Apple TV remote, a tap, or a click on a Mac.
        #if targetEnvironment(macCatalyst)
        let how = "click"
        #elseif os(iOS)
        let how = "touch"
        #else
        let how = "remote"
        #endif
        let txt = ["v": "1.0", "fp": fingerprint, "name": name, "role": "receiver", "pin": how].mapValues { Data($0.utf8) }
        s.setTXTRecord(NetService.data(fromTXTRecord: txt))
        s.publish()
        service = s
    }

    /// Something to say on the resting screen (a computer that stopped answering, a PIN that didn't match), and since
    /// when: it goes after a minute, or once a computer pairs or shows.
    private var said: (text: String, at: Date)?

    private func showWaiting(pin: String?) {
        waiting.isHidden = false
        waiting.show(pin: pin, address: "\(address()):\(port)")
        if let said {
            let left = 60 - Date().timeIntervalSince(said.at)
            if left > 0 {
                waiting.showProblem(said.text)
                DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in
                    guard let self, self.said?.at == said.at else { return }
                    self.said = nil
                    if !self.showing { self.showWaiting(pin: self.pin) }
                }
            } else {
                self.said = nil
            }
        }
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
        let slot = UInt32(e["slot"] as? Int ?? 0)
        if t == "audio", let data {
            let at = e["play_at_us"] as? Int64 ?? 0
            DispatchQueue.main.async {
                // With several computers showing, the focused one's sound.
                guard slot == self.focused else { return }
                if self.sound == nil { self.sound = Sound() }
                self.sound?.push(data, playAtUs: at)
            }
            return
        }
        if t == "frame", let data {
            let showAt = e["show_at_us"] as? Int64 ?? 0
            let captured = e["captured_us"] as? Int64 ?? 0
            slotsLock.lock()
            let tile = bySlot[slot]
            slotsLock.unlock()
            guard let tile else { return }
            frames.async { self.enqueue(tile, data, showAt: showAt, captured: captured) }
            return
        }
        DispatchQueue.main.async { self.handle(t, e) }
    }

    private func enqueue(_ tile: Tile, _ au: Data, showAt: Int64, captured: Int64) {
        if tile.video.status == .failed {
            tile.video.flush()
            odp_receiver_decoder_failed(receiver, tile.slot)
        }
        guard let sb = tile.h264.sample(au, ptsUs: showAt > 0 ? showAt : nowUs(), immediately: showAt == 0) else { return }
        tile.video.enqueue(sb)
        // Every 5 s, the median delay from capture to the display layer (odp sync.latency).
        if captured > 0 {
            tile.delays.append(nowUs() - captured)
            if tile.delays.count > 300 { tile.delays.removeFirst(150) }
            if Date().timeIntervalSince(tile.reported) >= 5, tile.delays.count >= 10 {
                odp_receiver_latency(receiver, tile.slot, tile.delays.sorted()[tile.delays.count / 2])
                tile.reported = Date()
            }
        }
    }

    private func handle(_ t: String, _ e: [String: Any]) {
        switch t {
        case "pin":
            if let pin = e["pin"] as? String { checkLog("odp pin \(pin)") }
            pin = e["pin"] as? String
            showCode()
            if !showing { showWaiting(pin: pin) }
        case "paired":
            keepFiles()
            said = nil
            if !showing { showWaiting(pin: pin) }
        case "problem":
            checkLog("odp problem \(e["text"] as? String ?? "")")
            // Before it starts, the reason it couldn't; once listening, what went wrong, on the resting screen.
            guard let text = e["text"] as? String else { break }
            if receiver == nil {
                waiting.showProblem("Couldn't start listening for computers: \(text).")
            } else {
                said = (text, Date())
                if !showing { showWaiting(pin: pin) }
            }
        case "started":
            said = nil
            // The settings close: the picture has the screen and the remote.
            panel.close()
            waiting.isHidden = true
            let slot = UInt32(e["slot"] as? Int ?? 0)
            // A computer starting again keeps its tile; a new one gets the next (and the remote, as the receiver
            // gives it).
            let tile: Tile
            if let t = bySlot[slot] {
                tile = t
            } else {
                tile = Tile(slot: slot, timebase: timebase)
                tiles.append(tile)
                slotsLock.lock()
                bySlot[slot] = tile
                slotsLock.unlock()
                stage.addSubview(tile.view)
            }
            setFocus(slot)
            // Screen readers say whose screen each tile shows.
            tile.view.isAccessibilityElement = true
            tile.view.accessibilityLabel = "\((e["host"] as? String) ?? "A computer")'s screen"
            // A screen of a wall: only its part of the picture (each 0..65535), enlarged to fill the tile.
            if let r = e["region"] as? [String: Any], let x = r["x"] as? Double, let y = r["y"] as? Double, let w = r["w"] as? Double, let h = r["h"] as? Double, w > 0, h > 0 {
                tile.region = CGRect(x: x / 65535, y: y / 65535, width: w / 65535, height: h / 65535)
            } else {
                tile.region = nil
            }
            tile.host = (e["host"] as? String) ?? "the computer"
            arrange()
            showCode()
            hint.isHidden = false
            unhint?.invalidate()
            unhint = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.hint.isHidden = true }
            reportOutput()
            // Its codec (the computer chose it from this screen's list).
            let hevc = (e["codec"] as? String) == "hevc"
            let av1 = (e["codec"] as? String) == "av1"
            frames.async { tile.h264.hevc = hevc; tile.h264.av1 = av1 }
            frames.async { tile.video.flush() }
            // The first frame decoded is a key frame.
            odp_receiver_decoder_failed(receiver, slot)
        case "stopped":
            waiting.wake()
            let slot = UInt32(e["slot"] as? Int ?? 0)
            guard let tile = bySlot[slot] else { return }
            if slot == focused { panel.close() }
            hint.isHidden = true
            slotsLock.lock()
            bySlot[slot] = nil
            slotsLock.unlock()
            tiles.removeAll { $0 === tile }
            frames.async { tile.video.flushAndRemoveImage() }
            tile.view.removeFromSuperview()
            if focused == slot { setFocus(tiles.last?.slot ?? 0) }
            arrange()
            showCode()
            if !showing { showWaiting(pin: pin) }
        case "renamed":
            waiting.setName(e["name"] as? String ?? "Apple TV")
            if !showing { showWaiting(pin: pin) }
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

    #if os(iOS)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        if !showing && !panel.isOpen { odp_receiver_pairing(receiver, true) }
    }

    @objc private func held(_ g: UILongPressGestureRecognizer) {
        guard !panel.isOpen, g.state == .began else { return }
        if !showing { openSettings(); return }
        // The middle of the top edge: this screen's panel over the picture.
        let p = g.location(in: view)
        guard p.y < view.safeAreaInsets.top + max(44, view.bounds.height / 12), p.x > view.bounds.width / 4, p.x < view.bounds.width * 3 / 4 else { return }
        openHere()
    }
    #endif

    #if os(tvOS)
    private let hints = (list: "Select chooses · Menu closes", page: "Select chooses · Menu goes back")
    #elseif targetEnvironment(macCatalyst)
    private let hints = (list: "Click a line · Esc closes", page: "Click a line · Esc goes back")
    #else
    private let hints = (list: "Tap a line · tap outside to close", page: "Tap a line · tap outside to close")
    #endif

    private var roomLine: String { room ? "Stop being a meeting room's screen" : "Make this a meeting room's screen" }
    private static let forgetLine = "Forget the computers paired here…"

    /// This screen's settings (omninput-screen SCREENS.md): rename, meeting room, forget the computers paired here
    /// (once one is), about, close. `at` chooses a line by its words.
    func openSettings(at: String? = nil) {
        guard !showing else { return }
        var items: [(String, () -> Void)] = [
            ("Rename this screen…", { [weak self] in self?.askName() }),
            (roomLine, { [weak self] in
                guard let self else { return }
                self.setRoom(!self.room)
                self.openSettings(at: self.roomLine)
            }),
        ]
        // Forgetting is offered once a computer is paired here (a screen given away or moved to another place).
        let hosts = pairedHosts()
        if !hosts.isEmpty { items.append((ScreenController.forgetLine, { [weak self] in self?.askForget(hosts) })) }
        items.append(("About this screen", { [weak self] in self?.about() }))
        items.append(("Close", { [weak self] in self?.panel.close() }))
        let chosen = at.flatMap { a in items.firstIndex { $0.0 == a } } ?? 0
        panel.show(Panel.Page(title: "This screen", text: nil, lines: items.map { $0.0 }, chosen: chosen, hint: hints.list),
                   choose: { i in items[i].1() }, back: { [weak self] in self?.panel.close() })
    }

    /// About this screen: its name, address and version.
    private func about() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? ""
        let addr = address()
        let lines = ["Name: \(waiting.screenName)", "Address: \(addr == "?" ? "not on a network" : "\(addr):\(port)")",
                     "Omninput Screen \(version)\(build.isEmpty ? "" : " (\(build))")", "Back"]
        panel.show(Panel.Page(title: "About this screen", text: nil, lines: lines, chosen: lines.count - 1, hint: hints.page),
                   choose: { [weak self] _ in self?.openSettings(at: "About this screen") },
                   back: { [weak self] in self?.openSettings(at: "About this screen") })
    }

    /// The computers paired here: (id, name).
    private func pairedHosts() -> [(String, String)] {
        guard let receiver, let raw = odp_receiver_info(receiver) else { return [] }
        let info = (try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8))) as? [String: Any] ?? [:]
        odp_receiver_free_string(raw)
        return (info["hosts"] as? [[String: Any]] ?? []).compactMap { h in (h["id"] as? String).map { ($0, h["name"] as? String ?? "") } }
    }

    /// Forgets every computer paired here, once confirmed (Cancel first): each needs a PIN to show here again.
    private func askForget(_ hosts: [(String, String)]) {
        let title = hosts.count == 1 ? "Forget the computer paired here?" : "Forget the \(hosts.count) computers paired here?"
        panel.show(Panel.Page(title: title, text: "To show here again, each needs the PIN this screen shows.", lines: ["Forget", "Cancel"], chosen: 1, hint: hints.page),
                   choose: { [weak self] i in
                       guard let self else { return }
                       if i == 0 {
                           for (id, _) in hosts { odp_receiver_forget(self.receiver, id) }
                           self.panel.close()
                       } else {
                           self.openSettings(at: ScreenController.forgetLine)
                       }
                   },
                   back: { [weak self] in self?.openSettings(at: ScreenController.forgetLine) })
    }

    private func askName() {
        #if os(tvOS)
        let own = "the Apple TV's own name"
        #else
        let own = "this device's own name"
        #endif
        panel.ask(title: "Rename this screen", text: "Computers list it by this name. Leave it empty for \(own).", current: waiting.screenName,
                  keep: { [weak self] name in
                      guard let self else { return }
                      name.withCString { odp_receiver_rename(self.receiver, $0) }
                      self.openSettings(at: "Rename this screen…")
                  },
                  back: { [weak self] in self?.openSettings(at: "Rename this screen…") })
    }

    /// This screen's panel over a computer's picture (SCREENS.md, "The panel over a picture"): its sound's timing, in step
    /// with other screens or not (when others show the same), and stop. It is about the computer the remote controls.
    private func openHere(line: Int? = nil) {
        let slot = focused
        guard let tile = bySlot[slot], let c = odp_receiver_timing(receiver, slot) else { return }
        let json = String(cString: c)
        odp_receiver_free_string(c)
        guard let t = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any], let later = t["later_ms"] as? Int else { return }
        hint.isHidden = true
        let inStep = !(t["live"] as? Bool ?? false), grouped = t["grouped"] as? Bool ?? false
        let r = receiver
        let step = { [weak self] in
            odp_receiver_set_in_step(r, slot, !inStep)
            self?.openHere(line: 1)
        }
        let says = later > 0 ? "\(later) ms later" : later < 0 ? "\(-later) ms earlier" : "normal"
        var items: [(String, () -> Void)] = [("◀  Sound timing: \(says)  ▶", { [weak self] in
            _ = odp_receiver_set_later(r, slot, 0)
            self?.openHere(line: 0)
        })]
        if grouped { items.append(("In step with other screens: \(inStep ? "on" : "off")", step)) }
        items.append(("Stop showing \(tile.host)", { [weak self] in
            self?.panel.close()
            odp_receiver_end(r, slot)
        }))
        items.append(("Close", { [weak self] in self?.panel.close() }))
        letGo()
        #if os(tvOS)
        let keys = "◀ ▶ change · Select chooses · Menu closes"
        #else
        let keys = hints.list
        #endif
        // A meeting room: on Stop, so the next press sends the presenter away.
        panel.show(Panel.Page(title: "This screen", text: nil, lines: items.map { $0.0 }, chosen: line ?? (room ? items.count - 2 : 0), hint: keys),
                   choose: { i in items[i].1() }, back: { [weak self] in self?.panel.close() }, over: true) { [weak self] i, way in
            if i == 0 {
                _ = odp_receiver_set_later(r, slot, Int32(later + way * 5))
                self?.openHere(line: 0)
            } else if i == 1, grouped { step() }
        }
    }

    /// The keys held at the computer now.
    private var down: Set<UInt16> = []

    /// What is held as the panel opens comes up at the computer: its own let go is the panel's.
    private func letGo() {
        for u in down { odp_receiver_key(receiver, u, false, 0) }
        down = []
        #if os(iOS)
        let ids = Array(fingers.values)
        fingers = [:]
        if !ids.isEmpty {
            let at = [UInt16](repeating: 0x7FFF, count: ids.count)
            odp_receiver_touch(receiver, ids.count, ids, at, [UInt16](repeating: 0, count: ids.count), [UInt8](repeating: 2, count: ids.count))
        }
        #if targetEnvironment(macCatalyst)
        odp_receiver_pointer(receiver, 0x7FFF, 0, 0, 0)
        #endif
        #endif
    }

    #if os(iOS)

    /// Fingers' ids for the screen (small numbers, kept while each finger is down).
    private var fingers: [ObjectIdentifier: UInt8] = [:]

    /// Where the focused computer's picture is in the view (its shape fitted into its tile), for touch positions.
    private func pictureRect(_ t: Tile) -> CGRect {
        var r = t.video.frame
        if let f = t.h264.format {
            let d = CMVideoFormatDescriptionGetDimensions(f)
            if d.width > 0, d.height > 0, t.region == nil { r = AVMakeRect(aspectRatio: CGSize(width: Int(d.width), height: Int(d.height)), insideRect: t.video.frame) }
        }
        return r.offsetBy(dx: t.view.frame.minX, dy: t.view.frame.minY)
    }

    #if targetEnvironment(macCatalyst)
    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard showing, !panel.isOpen, let tile = bySlot[focused] else { return }
        let r = pictureRect(tile), p = g.location(in: view)
        odp_receiver_pointer(receiver, UInt16(max(0, min(1, (p.x - r.minX) / max(r.width, 1))) * 65535), UInt16(max(0, min(1, (p.y - r.minY) / max(r.height, 1))) * 65535), 0, 0)
    }
    #endif

    private func touches(_ touches: Set<UITouch>, _ event: UIEvent?, ending: Bool, began: Bool) {
        // The panel over the picture has the touches while it's open.
        guard showing, !panel.isOpen else { return }
        // A finger on another computer's tile gives it the keyboard and the touch.
        if began, tiles.count > 1, let p = touches.first?.location(in: view), let t = tiles.first(where: { $0.view.frame.contains(p) }), t.slot != focused {
            setFocus(t.slot)
            arrange()
        }
        guard let tile = bySlot[focused] else { return }
        let r = pictureRect(tile)
        let norm = { (v: CGFloat, at: CGFloat, n: CGFloat) -> UInt16 in UInt16(max(0, min(1, (v - at) / max(n, 1))) * 65535) }
        #if targetEnvironment(macCatalyst)
        // A Mac's mouse: the pointer with its left button.
        if let t = touches.first {
            let p = t.location(in: view)
            odp_receiver_pointer(receiver, norm(p.x, r.minX, r.width), norm(p.y, r.minY, r.height), ending ? 0 : 1, 0)
        }
        return
        #endif
        // The Pencil: as a pen, with its pressure.
        if let pencil = touches.first(where: { $0.type == .pencil }) {
            let p = pencil.location(in: view)
            let flags: UInt8 = ending ? 1 : 3
            let pressure = ending ? 0 : UInt16(min(1, pencil.force / max(pencil.maximumPossibleForce, 1)) * 65535)
            odp_receiver_pen(receiver, norm(p.x, r.minX, r.width), norm(p.y, r.minY, r.height), pressure, flags)
            return
        }
        // Every finger on the screen now, with the ones that just went down or up.
        var all = event?.allTouches?.filter { $0.type != .pencil } ?? touches
        all.formUnion(touches)
        var ids: [UInt8] = [], xs: [UInt16] = [], ys: [UInt16] = [], states: [UInt8] = []
        for t in all {
            let key = ObjectIdentifier(t)
            let id = fingers[key] ?? (0...254).map(UInt8.init).first { n in !fingers.values.contains(n) } ?? 0
            fingers[key] = id
            let p = t.location(in: view)
            let state: UInt8 = t.phase == .began ? 0 : (t.phase == .ended || t.phase == .cancelled) ? 2 : 1
            ids.append(id); xs.append(norm(p.x, r.minX, r.width)); ys.append(norm(p.y, r.minY, r.height)); states.append(state)
            if state == 2 { fingers[key] = nil }
        }
        odp_receiver_touch(receiver, ids.count, ids, xs, ys, states)
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { waiting.wake(); touches(t, e, ending: false, began: true) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { touches(t, e, ending: false, began: false) }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { touches(t, e, ending: true, began: false) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { touches(t, e, ending: true, began: false) }
    #endif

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
        checkLog("odp swipe \(g.name ?? "") showing=\(tiles.count)")
        if panel.isOpen {
            panel.swiped(g.direction)
            return
        }
        guard showing, let key = g.name.flatMap({ UInt16($0) }) else { return }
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
        showCode()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        waiting.wake()
        // The settings, while open, have the remote and the keyboard.
        if panel.isOpen, panel.pressed(presses) { return }
        checkLog("odp press \(presses.map { "\($0.type.rawValue)" }.joined(separator: ",")) showing=\(tiles.count)")
        // Several computers showing: the centre button held moves the remote to the next one (pressed, it goes to the
        // computer as usual, when it is let go).
        if tiles.count > 1, presses.contains(where: { $0.type == .select }) {
            selectWasHold = false
            let hold = DispatchWorkItem { [weak self] in
                guard let self, self.tiles.count > 1 else { return }
                self.selectWasHold = true
                let i = self.tiles.firstIndex { $0.slot == self.focused } ?? 0
                self.setFocus(self.tiles[(i + 1) % self.tiles.count].slot)
                self.arrange()
            }
            selectHeld = hold
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: hold)
            return
        }
        // Play/Pause held brings this screen's panel over the picture (pressed, it goes to the computer as usual, when let
        // go). Not Menu, as Back is elsewhere: tvOS leaves the app when Menu is held, and an app can't change that.
        if showing, presses.contains(where: { $0.type == .playPause }) {
            playWasHold = false
            let hold = DispatchWorkItem { [weak self] in
                guard let self, self.focused != 0 else { return }
                self.playWasHold = true
                self.openHere()
            }
            playHeld = hold
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: hold)
            return
        }
        guard showing else {
            // Nothing showing: Down (or Play/Pause) opens this screen's settings.
            if presses.contains(where: { $0.type == .downArrow || $0.type == .playPause || $0.key?.keyCode == .keyboardDownArrow }) {
                openSettings()
                return
            }
            // The centre button opens pairing (held: a meeting room); Menu leaves the app as usual.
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
        // A keyboard: Control-Option-Home brings this screen's panel, as in Omninput on a computer.
        if let k = presses.first(where: { $0.key?.keyCode == .keyboardHome })?.key, k.modifierFlags.contains([.control, .alternate]) {
            openHere()
            return
        }
        for p in presses { if let u = usage(p) { down.insert(u); odp_receiver_key(receiver, u, true, modifiers(p)) } }
    }

    private var playHeld: DispatchWorkItem?
    private var playWasHold = false

    /// The system took the presses (Menu held leaves for the Home Screen): nothing stays held at the computer.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        panel.released()
        playHeld?.cancel()
        playHeld = nil
        selectHeld?.cancel()
        selectHeld = nil
        letGo()
        super.pressesCancelled(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        panel.released()
        if let hold = playHeld, presses.contains(where: { $0.type == .playPause }) {
            hold.cancel()
            playHeld = nil
            if !playWasHold, showing {
                odp_receiver_key(receiver, 0x2C, true, 0)
                odp_receiver_key(receiver, 0x2C, false, 0)
            }
            return
        }
        // The panel took the press when it began (Menu there goes back, not out of the app).
        if panel.isOpen, !presses.contains(where: { $0.type == .select && selectHeld != nil }) { return }
        // Its last press closed it: that press's let go does nothing here either.
        if presses.contains(where: { $0.type == .select }), selectHeld == nil, !showing || tiles.count > 1 { return }
        if tiles.count > 1, presses.contains(where: { $0.type == .select }) {
            selectHeld?.cancel()
            selectHeld = nil
            if !selectWasHold {
                odp_receiver_key(receiver, 0x28, true, 0)
                odp_receiver_key(receiver, 0x28, false, 0)
            }
            return
        }
        guard showing else {
            if presses.contains(where: { $0.type == .select }) {
                selectHeld?.cancel()
                selectHeld = nil
                if !selectWasHold { odp_receiver_pairing(receiver, true) }
                return
            }
            super.pressesEnded(presses, with: event)
            return
        }
        // Only what went down there (the press that closed the panel is the panel's).
        for p in presses { if let u = usage(p), down.remove(u) != nil { odp_receiver_key(receiver, u, false, modifiers(p)) } }
    }
}

/// The name computers list this screen by until it's renamed. On a Mac, UIDevice gives only "iPad" (Mac Catalyst), so
/// the Mac's own host name is used instead: "Bens-iMac.local" shows as "Bens iMac".
func deviceName() -> String {
    let args = CommandLine.arguments  // -ScreenName <name>: a set name for store pictures
    if let i = args.firstIndex(of: "-ScreenName"), i + 1 < args.count { return args[i + 1] }
    #if targetEnvironment(macCatalyst)
    // gethostname, not ProcessInfo.hostName: the latter asks the network and can stall the app for many seconds.
    var buf = [CChar](repeating: 0, count: 256)
    var host = gethostname(&buf, buf.count) == 0 ? String(cString: buf) : ""
    if host.hasSuffix(".local") { host.removeLast(6) }
    host = host.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
    return host.isEmpty || host == "localhost" ? "Mac" : host
    #else
    return UIDevice.current.name
    #endif
}
