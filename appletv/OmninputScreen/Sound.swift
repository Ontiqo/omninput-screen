// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation

/// Playing the cast's sound in step with every other screen, the way multi-room speakers do it (the same as
/// Omninput's native/cast/src/playout.rs and its Mac helper): each 10 ms frame is due at a time on this TV's clock, the player knows when the next
/// sample it schedules reaches the speaker, and the difference is taken out by playing a touch faster or slower (at
/// most 0.2%, inaudible), never with gaps. Only a large error (the start, a gap in the network) is fixed at once.
final class Playout {
    static let resyncUs: Int64 = 15_000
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
        far = started && abs(e) > Playout.resyncUs ? far + 1 : 0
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

/// The cast's sound (odp L4 PCM: 16-bit, 48 kHz stereo, 10 ms a frame) on this TV's output, in step (Playout).
final class Sound {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    private let queue = DispatchQueue(label: "sound")
    private let playout = Playout()
    /// Samples scheduled on the player so far.
    private var scheduled: Int64 = 0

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

    /// When the next sample scheduled reaches the speaker, on this TV's clock (microseconds since 1970).
    private func lands() -> Int64 {
        let now = nowUs()
        guard let node = player.lastRenderTime, node.isHostTimeValid, let time = player.playerTime(forNodeTime: node) else { return now }
        let hostNow = mach_absolute_time()
        let renderedAt = now - Int64(AVAudioTime.seconds(forHostTime: hostNow > node.hostTime ? hostNow - node.hostTime : 0) * 1e6)
        // The player goes on counting while it has nothing to play (before the first sound, or when some came late),
        // and the next sound starts where it is by then: without this it would be told to land too early for as long
        // as that gap was.
        scheduled = max(scheduled, time.sampleTime)
        let ahead = scheduled - time.sampleTime
        // What the TV adds after the box (HDMI, the TV's own processing) as tvOS reports it.
        #if os(macOS)
        let latency = Int64(engine.outputNode.presentationLatency * 1e6)
        #else
        let latency = Int64((engine.outputNode.presentationLatency + AVAudioSession.sharedInstance().outputLatency) * 1e6)
        #endif
        return renderedAt + ahead * 1_000_000 / 48_000 + latency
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
            guard let out = self.playout.frame(samples, atUs: playAtUs, landsUs: self.lands()) else { return }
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
