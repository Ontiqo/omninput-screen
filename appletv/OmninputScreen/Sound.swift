// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation

/// Playing the cast's sound in step with every other screen, the way multi-room speakers do it (the same as
/// Omninput's native/cast/src/playout.rs and its Mac helper): each 10 ms frame is due at a time on this TV's clock, the player knows when the next
/// sample it schedules reaches the speaker, and the difference is taken out by playing a touch faster or slower (at
/// most 0.2%, inaudible), never with gaps. Only a large error (the start, a gap in the network) is fixed at once.
final class Playout {
    static let resyncUs: Int64 = 15_000
    /// How large an error is eased out at once (resyncUs in step; more where sound plays as it comes, see Reserve).
    var resync = Playout.resyncUs
    static let maxSkew = 0.002
    static let correctS = 2.0
    private var started = false
    private var err = 0.0
    private var rate = 0.0
    private var frac = 0.0
    private var prev: (Float, Float) = (0, 0)
    /// Frames in a row whose error was beyond resyncUs (a single odd reading of the device's position is ignored).
    private var far = 0
    /// An error still being eased out (microseconds; positive: late, so frames are shortened).
    private var ease: Int64 = 0

    /// One frame (interleaved stereo) due at `atUs` (0: as soon as possible), when the next sample would reach the
    /// speaker at `landsUs`. nil: leave it out (too late). Else silence (samples) to put first, and the samples.
    func frame(_ pcm: [Float], atUs: Int64, landsUs: Int64) -> (silence: Int, samples: [Float])? {
        if atUs == 0 { started = true; return (0, resample(pcm, speed: 1)) }
        let e = landsUs - atUs
        far = started && abs(e) > resync ? far + 1 : 0
        // Playing: a lasting error is eased out (each frame cross-faded with itself shifted, up to 5 ms a frame),
        // never a gap or a jump.
        if started && far >= 5 { far = 0; ease += e }
        if started && ease != 0 {
            let step = max(-5_000, min(ease, 5_000))
            ease -= step
            err = 0
            let s = min(Int(abs(step)) * 48 / 1000, pcm.count / 2 - 1)
            let out = step > 0 ? Playout.shorten(pcm, s) : Playout.lengthen(pcm, s)
            prev = (pcm[pcm.count - 2], pcm[pcm.count - 1])
            return (0, out)
        }
        if !started {
            far = 0
            if e > 0 { return nil }
            started = true; err = 0; rate = 0; frac = 0
            prev = (pcm[pcm.count - 2], pcm[pcm.count - 1])
            return (Int(-e * 48_000 / 1_000_000), pcm)
        }
        err += (Double(max(-Playout.resyncUs, min(e, Playout.resyncUs))) - err) * 0.1
        let s = err / 1e6
        // The lasting part builds up only while the speed isn't at its limit (it would carry on past zero).
        if abs(rate + s / Playout.correctS) < Playout.maxSkew {
            rate = min(max(rate + s * 0.01 / Playout.correctS, -Playout.maxSkew), Playout.maxSkew)
        }
        return (0, resample(pcm, speed: 1 + min(max(rate + s / Playout.correctS, -Playout.maxSkew), Playout.maxSkew)))
    }

    /// The frame `s` samples shorter, fading from itself into itself `s` samples on.
    static func shorten(_ pcm: [Float], _ s: Int) -> [Float] {
        let n = pcm.count / 2, m = n - s
        var out = [Float](repeating: 0, count: m * 2)
        for i in 0..<m {
            let w = Float(i) / Float(max(m, 1))
            for c in 0..<2 { out[i * 2 + c] = pcm[i * 2 + c] * (1 - w) + pcm[(i + s) * 2 + c] * w }
        }
        return out
    }

    /// The frame `s` samples longer, fading from itself into itself `s` samples back.
    static func lengthen(_ pcm: [Float], _ s: Int) -> [Float] {
        let n = pcm.count / 2
        var out = [Float](repeating: 0, count: (n + s) * 2)
        for i in 0..<(n + s) {
            for c in 0..<2 {
                if i < s { out[i * 2 + c] = pcm[i * 2 + c] }
                else if i < n {
                    let w = Float(i - s) / Float(max(n - s, 1))
                    out[i * 2 + c] = pcm[i * 2 + c] * (1 - w) + pcm[(i - s) * 2 + c] * w
                } else { out[i * 2 + c] = pcm[(i - s) * 2 + c] }
            }
        }
        return out
    }

    private func resample(_ pcm: [Float], speed: Double) -> [Float] {
        let n = pcm.count / 2
        var out: [Float] = []
        out.reserveCapacity(pcm.count + 4)
        var pos = frac - 1
        while pos < Double(n - 1) {
            let i = Int(pos.rounded(.down)), t = Float(pos - Double(i))
            for c in 0..<2 {
                let a = i < 0 ? (c == 0 ? prev.0 : prev.1) : pcm[i * 2 + c]
                let b = pcm[(i + 1) * 2 + c]
                out.append(a + (b - a) * t)
            }
            pos += speed
        }
        frac = pos - Double(n - 1)
        prev = (pcm[pcm.count - 2], pcm[pcm.count - 1])
        return out
    }
}

/// Sound held ready ahead of what's playing, so a piece that arrives late leaves no gap. Playing as it comes: `us` of
/// it, always. In step: what the group's time leaves; where that's too little (a TV with a long delay of its own), the
/// sound here plays `later` than the group's time. Both grow only when gaps keep coming, not for one hiccup.
final class Reserve {
    static let most: Int64 = 250_000
    private(set) var us: Int64 = 40_000
    private(set) var later: Int64 = 0
    /// Ready beyond what's needed (negative: short of it), from the last full stretch; nil: not known yet.
    private(set) var spare: Int64?
    private var gaps: [Int64] = []
    private var least = Int64.max
    private var since: Int64 = 0

    /// Each piece played in step, with how much was ready before it. Every 3 s: what's to spare, and a wait that's no
    /// longer needed is given back.
    func played(nowUs: Int64, aheadUs: Int64) {
        if since == 0 { since = nowUs }
        least = min(least, aheadUs)
        guard nowUs - since > 3_000_000 else { return }
        let over = least - us
        // Less wait makes less ready: what's to spare stays the same measure of the group's time.
        let back = over > 20_000 ? min(later, over) : 0
        later -= back
        spare = over - back
        (since, least) = (nowUs, Int64.max)
    }

    /// The group's time this TV needs for its sound, given the group's time now.
    func needs(groupUs: Int64) -> Int64? { spare.map { groupUs + later - $0 } }

    /// The player ran dry at `nowUs`. `lateUs`: how late a sample put on it now lands (in step only, else nil).
    func ranDry(nowUs: Int64, lateUs: Int64?) {
        gaps = gaps.filter { nowUs - $0 < 10_000_000 } + [nowUs]
        guard gaps.count >= 3 else { return }
        gaps = []
        if let lateUs {
            later = min(max(later + 20_000, lateUs + 30_000), Reserve.most)
            (since, least) = (nowUs, Int64.max)
        } else {
            us = min(us + 20_000, Reserve.most)
        }
    }
}

/// What the picture has to know of the sound (they're on threads of their own): how much later than the group's time it
/// plays, so the picture waits as long; and the group's time it needs, which the computer is told.
final class SoundTiming {
    private let lock = NSLock()
    private var (at, wait): (Int64, Int64) = (0, 0)
    private var needs: (Int64) -> Int64? = { _ in nil }

    func set(nowUs: Int64, _ r: Reserve) {
        let (later, spare) = (r.later, r.spare)
        lock.lock()
        defer { lock.unlock() }
        (at, wait) = (nowUs, later)
        needs = { g in spare.map { g + later - $0 } }
    }

    /// nil once no sound has come in step for 3 s.
    func now(nowUs: Int64) -> (later: Int64, needs: (Int64) -> Int64?)? {
        lock.lock()
        defer { lock.unlock() }
        return nowUs - at < 3_000_000 ? (wait, needs) : nil
    }
}

/// The cast's sound (odp L4 PCM: 16-bit, 48 kHz stereo, 10 ms a frame) on this TV's output, in step (Playout).
final class Sound {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    private let queue = DispatchQueue(label: "sound")
    private let playout = Playout()
    /// Samples scheduled on the player so far.
    private var scheduled: Int64 = 0
    private let reserve = Reserve()
    static let timing = SoundTiming()
    /// Check runs: told every 2 s how the sound goes. `old`: plays as builds up to 9 did, to compare.
    static var report: ((String) -> Void)?
    static var old = false
    private var told: Int64 = 0
    private var seen = (pieces: 0, gaps: 0, eased: 0, least: Int64.max, most: Int64.min)

    init() {
        #if !os(macOS) // (tests build this on a Mac)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
        player.play()
    }

    /// What this TV box adds after the player (its output, HDMI), as the system reports it. The engine's figure and the
    /// session's are the same delay, seen from two places: the larger, not both together.
    private func latency() -> Int64 {
        #if os(macOS)
        return Int64(engine.outputNode.presentationLatency * 1e6)
        #else
        let (engineS, sessionS) = (engine.outputNode.presentationLatency, AVAudioSession.sharedInstance().outputLatency)
        return Int64((Sound.old ? engineS + sessionS : max(engineS, sessionS)) * 1e6)
        #endif
    }

    /// When the next sample scheduled reaches the speaker, on this TV's clock (microseconds since 1970); how much is
    /// still to play before it; and whether the player had run dry.
    private func lands() -> (at: Int64, ahead: Int64, dry: Bool) {
        let now = nowUs()
        guard let node = player.lastRenderTime, node.isHostTimeValid, let time = player.playerTime(forNodeTime: node) else { return (now, 0, false) }
        let hostNow = mach_absolute_time()
        let renderedAt = now - Int64(AVAudioTime.seconds(forHostTime: hostNow > node.hostTime ? hostNow - node.hostTime : 0) * 1e6)
        // The player goes on counting while it has nothing to play (before the first sound, or when some came late),
        // and the next sound starts where it is by then: without this it would be told to land too early for as long
        // as that gap was.
        let dry = scheduled > 0 && time.sampleTime > scheduled
        scheduled = max(scheduled, time.sampleTime)
        let ahead = (scheduled - time.sampleTime) * 1_000_000 / 48_000
        return (renderedAt + ahead + latency(), ahead, dry)
    }

    /// How a piece due at `playAtUs` (0: as it comes) goes on the player: silence (samples) first, and its samples.
    private func place(_ samples: [Float], playAtUs: Int64) -> (silence: Int, samples: [Float])? {
        let next = lands()
        seen.pieces += 1
        seen.gaps += next.dry ? 1 : 0
        (seen.least, seen.most) = (min(seen.least, next.ahead), max(seen.most, next.ahead))
        if Sound.old { return playout.frame(samples, atUs: playAtUs, landsUs: next.at) }
        if playAtUs == 0 {
            if next.dry { reserve.ranDry(nowUs: nowUs(), lateUs: nil) }
            playout.resync = 60_000
            // Nothing left to play (or the start): the reserve is made again, then this piece.
            let fill = next.ahead <= 0 ? reserve.us : 0
            guard let out = playout.frame(samples, atUs: 1, landsUs: 1 + next.ahead + fill - reserve.us) else { return nil }
            return (out.silence + Int(fill * 48 / 1000), out.samples)
        }
        playout.resync = Playout.resyncUs
        let before = reserve.later
        if next.dry { reserve.ranDry(nowUs: nowUs(), lateUs: next.at - playAtUs) }
        reserve.played(nowUs: nowUs(), aheadUs: next.ahead)
        Sound.timing.set(nowUs: nowUs(), reserve)
        // Later from here on: the wait goes in now, where the sound had stopped anyway.
        let wait = reserve.later > before ? max(0, playAtUs + reserve.later - next.at) : 0
        guard let out = playout.frame(samples, atUs: playAtUs + reserve.later, landsUs: next.at + wait) else { return nil }
        return (out.silence + Int(wait * 48 / 1000), out.samples)
    }

    private func tell(_ playAtUs: Int64) {
        guard let report = Sound.report, nowUs() - told > 2_000_000 else { return }
        told = nowUs()
        var delays = "engine \(Int(engine.outputNode.presentationLatency * 1e6)) us"
        #if !os(macOS)
        let s = AVAudioSession.sharedInstance()
        delays += ", session \(Int(s.outputLatency * 1e6)) us, a turn \(Int(s.ioBufferDuration * 1e6)) us, \(Int(s.sampleRate)) Hz"
        #endif
        report("odp sound \(Sound.old ? "old" : "new") \(playAtUs == 0 ? "as it comes" : "in step"): \(seen.pieces) pieces, \(seen.gaps) gaps, \(seen.eased) eased, ready \(seen.least / 1000)-\(seen.most / 1000) ms, reserve \(reserve.us / 1000), later \(reserve.later / 1000), spare \((reserve.spare ?? 0) / 1000); \(delays)")
        seen = (0, 0, 0, Int64.max, Int64.min)
    }

    func stop() {
        player.stop()
        engine.stop()
    }

    /// `playAtUs`: this TV's clock, microseconds since 1970 (0: now).
    func push(_ pcm: Data, playAtUs: Int64) {
        queue.async {
            let n = pcm.count / 4
            guard n > 0 else { return }
            var samples = [Float](repeating: 0, count: n * 2)
            pcm.withUnsafeBytes { raw in
                let s = raw.bindMemory(to: Int16.self)
                for i in 0..<(n * 2) { samples[i] = Float(Int16(littleEndian: s[i])) / 32768 }
            }
            let placed = self.place(samples, playAtUs: playAtUs)
            if let placed, abs(placed.samples.count / 2 - n) > 8 { self.seen.eased += 1 }
            self.tell(playAtUs)
            guard let out = placed else { return }
            if out.silence > 0, let quiet = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(out.silence)) {
                quiet.frameLength = AVAudioFrameCount(out.silence)
                for c in 0..<2 { quiet.floatChannelData![c].update(repeating: 0, count: out.silence) }
                self.player.scheduleBuffer(quiet, completionHandler: nil)
                self.scheduled += Int64(out.silence)
            }
            let frames = out.samples.count / 2
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            let (l, r) = (buffer.floatChannelData![0], buffer.floatChannelData![1])
            for i in 0..<frames { l[i] = out.samples[i * 2]; r[i] = out.samples[i * 2 + 1] }
            self.player.scheduleBuffer(buffer, completionHandler: nil)
            self.scheduled += Int64(frames)
        }
    }
}
