// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation

/// Playing the cast's sound in step with every other screen, the way multi-room speakers do it (the same as
/// Omninput's native/cast/src/playout.rs and its Mac helper): each 10 ms frame is due at a time on this TV's clock, the player knows when the next
/// sample it schedules reaches the speaker, and the difference is taken out by playing a touch faster or slower,
/// changing gradually and by at most 0.3%. Only a large error (the start, a gap in the network) is fixed at once.
final class Playout {
    /// The most the speed changes (0.3%), and how fast it gets there, per frame.
    static let maxSkew = 0.003, slew = 0.000_06
    /// How much of the error (seconds) goes into the speed, and into the device's rate as learnt, each second.
    static let pull = 0.4, learn = 0.03
    /// Errors under this (microseconds) teach the device's rate, taken to be at most this far off.
    static let learnUs: Int64 = 3_000, maxRate = 0.0015
    /// Readings the error is taken from: their median, over half a second.
    static let readings = 51
    /// Beyond this (microseconds): one short dip instead, at a quiet moment waited for this many frames at most.
    static let jumpUs: Int64 = 60_000, quietWait = 300
    /// Input samples each side that an in-between sample is worked out from, and the steps between two samples.
    static let taps = 16, phases = 256

    private var started = false
    private var read: [Int64] = []
    private var frac = 0.0
    private var before = [Float](repeating: 0, count: 4 * Playout.taps)
    private var skew = 0.0
    private var rate = 0.0
    private var waited = 0
    private var loud = 0.0
    /// Sound still to leave out (microseconds), and whether the next frame fades in.
    private var skip: Int64 = 0
    private var fadeIn = false

    /// The interpolation filter (a windowed sinc): phases + 1 rows of 2 * taps weights, each adding up to 1.
    private static let filter: [Float] = {
        var out: [Float] = []
        for p in 0...phases {
            let row = (0..<(2 * taps)).map { k -> Double in
                let d = Double(k) - Double(taps - 1) - Double(p) / Double(phases)
                let sinc = abs(d) < 1e-9 ? 1 : sin(.pi * d) / (.pi * d)
                let w = max(-1, min(d / Double(taps), 1)) * .pi
                return sinc * (0.42 + 0.5 * cos(w) + 0.08 * cos(2 * w))
            }
            let sum = row.reduce(0, +)
            out += row.map { Float($0 / sum) }
        }
        return out
    }()

    /// One frame (interleaved stereo) due at `atUs` (0: as soon as possible), when the next sample would reach the
    /// speaker at `landsUs`. nil: leave it out (too late). Else silence (samples) to put first, and the samples.
    func frame(_ pcm: [Float], atUs: Int64, landsUs: Int64) -> (silence: Int, samples: [Float])? {
        if atUs == 0 { started = true; return (0, resample(pcm, speed: 1)) }
        let e = landsUs - atUs
        if !started {
            if e > 0 { return nil }
            started = true
            return (Int(-e * 48_000 / 1_000_000), resample(pcm, speed: 1))
        }
        // The rest of a jump: this much sound is left out.
        let frameUs = Int64(pcm.count / 2) * 1_000_000 / 48_000
        if skip >= frameUs { skip -= frameUs; return nil }
        read.append(e)
        if read.count > Playout.readings { read.removeFirst() }
        // Too few readings yet to tell an error from a single odd one.
        let mid = read.count < 5 ? 0 : read.sorted()[read.count / 2]

        let power = pcm.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(pcm.count, 1))
        loud += (power - loud) * 0.01
        if abs(mid) > Playout.jumpUs && read.count == Playout.readings {
            waited += 1
            if power < loud * 0.05 || waited > Playout.quietWait { return (0, jump(pcm, mid)) }
        } else {
            waited = 0
        }

        let s = Double(mid) / 1e6
        if abs(mid) < Playout.learnUs {
            rate = max(-Playout.maxRate, min(rate + s * Playout.learn * 0.01, Playout.maxRate))
        }
        // Late: play a touch faster (more input per output sample).
        let want = max(-Playout.maxSkew, min(rate + s * Playout.pull, Playout.maxSkew))
        skew += max(-Playout.slew, min(want - skew, Playout.slew))
        var out = resample(pcm, speed: 1 + skew)
        if fadeIn { fadeIn = false; Playout.fade(&out, rising: true) }
        return (0, out)
    }

    /// A large error, at once: this frame fades out, then silence (early) or sound left out (late), then a fade in.
    private func jump(_ pcm: [Float], _ err: Int64) -> [Float] {
        var out = resample(pcm, speed: 1)
        Playout.fade(&out, rising: false)
        if err > 0 { skip = err } else { out += [Float](repeating: 0, count: Int(-err * 48_000 / 1_000_000) * 2) }
        read = []
        (waited, skew, fadeIn) = (0, rate, true)
        return out
    }

    private static func fade(_ out: inout [Float], rising: Bool) {
        let n = out.count / 2
        for i in 0..<n {
            let t = Float(i) / Float(n), w = rising ? t : 1 - t
            out[i * 2] *= w
            out[i * 2 + 1] *= w
        }
    }

    /// `speed` input samples per output sample, each worked out from the 2 * taps around it.
    private func resample(_ pcm: [Float], speed: Double) -> [Float] {
        let input = before + pcm
        let n = pcm.count / 2, width = 2 * Playout.taps
        var out: [Float] = []
        out.reserveCapacity(pcm.count + 8)
        var pos = frac
        input.withUnsafeBufferPointer { x in
            Playout.filter.withUnsafeBufferPointer { f in
                while pos < Double(n) {
                    let i = Int(pos), part = (pos - Double(i)) * Double(Playout.phases)
                    let row = Int(part), t = Float(part - Double(row))
                    let a = row * width, b = min(row + 1, Playout.phases) * width
                    var l: Float = 0, r: Float = 0
                    for k in 0..<width {
                        let w = f[a + k] + (f[b + k] - f[a + k]) * t
                        l += x[(i + k) * 2] * w
                        r += x[(i + k) * 2 + 1] * w
                    }
                    out.append(l)
                    out.append(r)
                    pos += speed
                }
            }
        }
        frac = pos - Double(n)
        before = Array(input[(n * 2)...])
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
    /// The group's time this TV needs for its sound: the most of the last few stretches; nil: not known yet.
    var needs: Int64? { stretches.max() }
    private var stretches: [Int64] = []
    private var gaps: [Int64] = []
    private var least = Int64.max
    private var since: Int64 = 0

    /// Each piece in step, with how long before its time it came (once on the player, played on time), and the group's
    /// time then. Every 3 s: what the TV needs, and a wait that's no longer needed is given back. Measured by when
    /// pieces come, not by what happens to be ready: that swings while the sound catches up with a move.
    func played(nowUs: Int64, earlyUs: Int64, groupUs: Int64) {
        if since == 0 { since = nowUs }
        least = min(least, earlyUs - later - groupUs)
        guard nowUs - since > 3_000_000 else { return }
        stretches = stretches.suffix(3) + [us - least]
        let over = least + groupUs + later - us
        if over > 20_000 { later -= min(later, over) }
        (since, least) = (nowUs, Int64.max)
    }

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
    private var needs: Int64?
    private var groupUs: Int64 = 0

    func set(nowUs: Int64, _ r: Reserve) {
        let (later, need) = (r.later, r.needs)
        lock.lock()
        defer { lock.unlock() }
        (at, wait, needs) = (nowUs, later, need)
    }

    /// The group's time, which the pictures carry.
    var group: Int64 {
        get { lock.lock(); defer { lock.unlock() }; return groupUs }
        set { lock.lock(); defer { lock.unlock() }; groupUs = newValue }
    }

    /// nil once no sound has come in step for 3 s.
    func now(nowUs: Int64) -> (later: Int64, needs: Int64?)? {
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
    /// Check runs: told every 2 s how the sound goes.
    static var report: ((String) -> Void)?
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
        return Int64(max(engineS, sessionS) * 1e6)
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
        if playAtUs == 0 {
            if next.dry { reserve.ranDry(nowUs: nowUs(), lateUs: nil) }
            // Nothing left to play (or the start): the reserve is made again, then this piece.
            let fill = next.ahead <= 0 ? reserve.us : 0
            guard let out = playout.frame(samples, atUs: 1, landsUs: 1 + next.ahead + fill - reserve.us) else { return nil }
            return (out.silence + Int(fill * 48 / 1000), out.samples)
        }
        let before = reserve.later
        if next.dry { reserve.ranDry(nowUs: nowUs(), lateUs: next.at - playAtUs) }
        // On time, this piece would have had as much ready before it as it came early.
        reserve.played(nowUs: nowUs(), earlyUs: next.ahead - (next.at - playAtUs - reserve.later), groupUs: Sound.timing.group)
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
        report("odp sound \(playAtUs == 0 ? "as it comes" : "in step"): \(seen.pieces) pieces, \(seen.gaps) gaps, \(seen.eased) eased, ready \(seen.least / 1000)-\(seen.most / 1000) ms, reserve \(reserve.us / 1000), later \(reserve.later / 1000), needs \((reserve.needs ?? 0) / 1000); \(delays)")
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
