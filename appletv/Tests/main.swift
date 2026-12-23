// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Checks for the Apple TV (and iPad and iPhone) app's own logic, run on a Mac: ./test.sh
// The sound playout against a model sound device, and H.264 access units split into NAL units and made into samples.
import CoreMedia
import Foundation

func nowUs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000_000) }

var failed = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok    \(what)" : "FAIL  \(what)")
    if !ok { failed += 1 }
}

/// A sound device: what's queued plays out in real time; the next sample written is heard after the queue and `delayUs`.
final class Device {
    var delayUs: Int64
    var queuedUs = 0.0
    init(_ delayUs: Int64) { self.delayUs = delayUs }
    func lands(_ now: Int64) -> Int64 { now + Int64(queuedUs) + delayUs }
    func write(silence: Int, samples: Int) { queuedUs += Double(silence + samples / 2) * 1000 / 48 }
    func tick(_ us: Int64) { queuedUs = max(0, queuedUs - Double(us)) }
}

/// `frames` frames 10 ms apart, each due 100 ms after it is made; each frame's error (lands - due).
func run(_ p: Playout, _ d: Device, _ frames: Int, change: (Int) -> Void = { _ in }) -> [Int64] {
    let frame = [Float](repeating: 0.1, count: 960)
    var errors: [Int64] = []
    var now: Int64 = 0
    for k in 0..<frames {
        change(k)
        let due = Int64(k) * 10_000 + 100_000
        let e = d.lands(now) - due
        if let out = p.frame(frame, atUs: due, landsUs: d.lands(now)) {
            if out.samples.isEmpty { check(false, "a frame with no sound at \(k)") }
            d.write(silence: out.silence, samples: out.samples.count)
            errors.append(e)
        }
        now += 10_000
        d.tick(10_000)
    }
    return errors
}

do {
    let errors = run(Playout(), Device(40_000), 300)
    check(errors.dropFirst(5).allSatisfy { abs($0) < 1_000 }, "sound starts on time and stays there")
}
do {
    let d = Device(40_000)
    let errors = run(Playout(), d, 2_000) { k in if k == 200 { d.delayUs += 30_000 } }
    let worst = errors.dropFirst(1_800).map { abs($0) }.max() ?? 0
    check(worst < 1_000 && errors.count == 2_000, "a lasting jump is eased out without gaps (still \(worst) us off)")
}
do {
    let d = Device(40_000)
    let errors = run(Playout(), d, 900) { k in if k == 100 { d.delayUs += 8_000 } }
    check(errors.dropFirst(700).filter { abs($0) > 2_000 }.isEmpty, "a small steady error is taken out by speed alone")
}

// The sound stays clean while an error goes: what's left of the worst 10 ms once the best-fitting tone is taken out.
for hz in [443.0, 9871.0] {
    let p = Playout(), d = Device(40_000)
    var heard: [Double] = [], now: Int64 = 0
    for k in 0..<1_200 {
        if k == 100 { d.delayUs += 20_000 }
        let tone = (0..<480).flatMap { i -> [Float] in
            let v = Float(sin(Double(k * 480 + i) / 48_000 * hz * 2 * .pi) * 0.4)
            return [v, v]
        }
        if let out = p.frame(tone, atUs: Int64(k) * 10_000 + 100_000, landsUs: d.lands(now)) {
            d.write(silence: out.silence, samples: out.samples.count)
            for i in 0..<(out.samples.count / 2) { heard.append(Double(out.samples[i * 2])) }
        }
        now += 10_000
        d.tick(10_000)
    }
    func rest(_ from: Int, _ f: Double) -> Double {
        var ss = 0.0, cc = 0.0, sc = 0.0, ys = 0.0, yc = 0.0, yy = 0.0
        for i in 0..<480 {
            let a = Double(i) / 48_000 * f * 2 * .pi, s = sin(a), c = cos(a), y = heard[from + i]
            ss += s * s; cc += c * c; sc += s * c; ys += y * s; yc += y * c; yy += y * y
        }
        let det = ss * cc - sc * sc
        return max(yy - (ys * cc - yc * sc) / det * ys - (yc * ss - ys * sc) / det * yc, 0) / yy
    }
    var worst = 0.0
    for from in stride(from: 960, to: heard.count - 480, by: 480) {
        var lo = hz * 0.996, hi = hz * 1.004
        for _ in 0..<24 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            if rest(from, a) < rest(from, b) { hi = b } else { lo = a }
        }
        worst = max(worst, rest(from, lo))
    }
    let db = 10 * log10(worst)
    check(db < -45, "\(Int(hz)) Hz stays clean while 20 ms goes (unwanted sound at \(Int(db)) dB)")
}

do {
    let r = Reserve()
    r.ranDry(nowUs: 1, lateUs: 10_000)
    check(r.later == 0, "one gap changes nothing")
    r.ranDry(nowUs: 2, lateUs: 10_000)
    r.ranDry(nowUs: 3, lateUs: 40_000)
    check(r.later == 70_000, "gaps that keep coming make the sound wait (\(r.later) us)")
    for k in 0...400 { r.played(nowUs: 10 + Int64(k) * 10_000, aheadUs: 40_000) }
    check(r.later == 70_000 && r.needs(groupUs: 150_000) == 220_000, "a wait that's needed stays, and the group is asked for it")
    // The group gives 70 ms more: that much more is ready, and the wait goes.
    for k in 401...1300 { r.played(nowUs: 10 + Int64(k) * 10_000, aheadUs: 40_000 + 70_000 - (70_000 - r.later)) }
    check(r.later == 0 && r.needs(groupUs: 220_000) == 220_000, "given the time, the wait goes and the need is the same (\(r.later), \(r.needs(groupUs: 220_000) ?? -1))")
    let t = SoundTiming()
    t.set(nowUs: 1_000_000, r)
    check(t.now(nowUs: 2_000_000)?.later == 0 && t.now(nowUs: 5_000_000) == nil, "the picture follows the sound only while there is some")
}

do {
    let au = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5, 0])
    let units = nalUnits(au)
    check(units.map { $0.first ?? 0 } == [0x67, 0x68, 0x65] && units.last == Data([0x65, 4, 5]), "NAL units split at 3- and 4-byte start codes, trailing zeros dropped")
}

// The conformance host's colour bars (odp/conformance/bars.frames: length, key flag, access unit), when given.
if CommandLine.arguments.count > 1, let bars = FileManager.default.contents(atPath: CommandLine.arguments[1]) {
    let b = [UInt8](bars)
    var samples = 0, key = false, at = 0
    let h = H264()
    while at + 5 <= b.count {
        let n = Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
        if at == 0 { key = b[4] == 1 }
        if h.sample(Data(b[(at + 5)..<(at + 5 + n)]), ptsUs: Int64(samples) * 33_333, immediately: false) != nil { samples += 1 }
        at += 5 + n
    }
    let d = h.format.map { CMVideoFormatDescriptionGetDimensions($0) }
    check(key && samples > 10, "the colour bars become \(samples) samples")
    check(d.map { $0.width > 0 && $0.height > 0 } ?? false, "their size is read from the stream (\(d.map { "\($0.width)x\($0.height)" } ?? "none"))")
}

// AV1: colour bars from SVT-AV1 (Tests/bars.av1.framed: key flag, length, temporal unit). The format and samples are
// made without decoding (decoding needs an M3-class chip).
let av1Path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("bars.av1.framed").path
if let clip = FileManager.default.contents(atPath: av1Path) {
    let b = [UInt8](clip)
    var samples = 0, at = 0
    let h = H264()
    h.av1 = true
    while at + 5 <= b.count {
        let n = Int(b[at + 1]) << 24 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 8 | Int(b[at + 4])
        if h.sample(Data(b[(at + 5)..<(at + 5 + n)]), ptsUs: Int64(samples) * 33_333, immediately: false) != nil { samples += 1 }
        at += 5 + n
    }
    let d = h.format.map { CMVideoFormatDescriptionGetDimensions($0) }
    check(samples == 60, "the AV1 colour bars become \(samples) samples")
    check(d.map { $0.width == 1280 && $0.height == 720 } ?? false, "AV1's size is read from its sequence header (\(d.map { "\($0.width)x\($0.height)" } ?? "none"))")
    check(h.format.map { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AV1 } ?? false, "the format is AV1 with its av1C")
} else {
    check(false, "the AV1 clip is at \(av1Path)")
}

// HEVC: colour bars from a Windows computer's graphics card (Tests/bars.hevc.framed: key flag, length, access unit).
let hevcPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("bars.hevc.framed").path
if let clip = FileManager.default.contents(atPath: hevcPath) {
    let b = [UInt8](clip)
    var samples = 0, at = 0
    let h = H264()
    h.hevc = true
    while at + 5 <= b.count {
        let n = Int(b[at + 1]) << 24 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 8 | Int(b[at + 4])
        if h.sample(Data(b[(at + 5)..<(at + 5 + n)]), ptsUs: Int64(samples) * 33_333, immediately: false) != nil { samples += 1 }
        at += 5 + n
    }
    let d = h.format.map { CMVideoFormatDescriptionGetDimensions($0) }
    check(samples > 250, "the HEVC colour bars become \(samples) samples")
    check(d.map { $0.width == 1280 && $0.height == 720 } ?? false, "HEVC's size is read from its parameter sets (\(d.map { "\($0.width)x\($0.height)" } ?? "none"))")
} else {
    check(false, "the HEVC clip is at \(hevcPath)")
}

print(failed == 0 ? "all checks passed" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
