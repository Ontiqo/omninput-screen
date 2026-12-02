// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreMedia
import Foundation

/// The NAL units of an Annex B access unit.
func nalUnits(_ au: Data) -> [Data] {
    let b = [UInt8](au)
    var units: [Data] = []
    var start: Int?
    var i = 0
    while i + 3 <= b.count {
        let three = b[i] == 0 && b[i + 1] == 0 && b[i + 2] == 1
        let four = i + 4 <= b.count && b[i] == 0 && b[i + 1] == 0 && b[i + 2] == 0 && b[i + 3] == 1
        if three || four {
            if let s = start { units.append(Data(b[s..<i])) }
            i += four ? 4 : 3
            start = i
        } else { i += 1 }
    }
    if let s = start, s < b.count { units.append(Data(b[s...])) }
    return units.map { u in var u = u; while u.last == 0 { u.removeLast() }; return u }.filter { !$0.isEmpty }
}

/// The OBUs of an AV1 temporal unit (low-overhead format, each with its size): (type, the whole OBU).
func av1Obus(_ tu: Data) -> [(UInt8, Data)] {
    let b = [UInt8](tu)
    var out: [(UInt8, Data)] = []
    var i = 0
    while i < b.count {
        let header = b[i]
        let kind = (header >> 3) & 0x0F
        var p = i + 1 + ((header & 0x04) != 0 ? 1 : 0)
        guard header & 0x02 != 0 else { out.append((kind, Data(b[i...]))); break }
        var size = 0, shift = 0
        while p < b.count {
            let c = b[p]; p += 1
            size |= Int(c & 0x7F) << shift
            if c & 0x80 == 0 || shift > 49 { break }
            shift += 7
        }
        guard p + size <= b.count else { break }
        out.append((kind, Data(b[i..<(p + size)])))
        i = p + size
    }
    return out
}

/// What VideoToolbox needs from an AV1 sequence header OBU: the picture's size and the av1C record (profile, level,
/// tier, bit depth and chroma, then the sequence header itself as its configuration OBU). 8-bit 4:2:0 is assumed for
/// the colour fields beyond the bit depth flag (what casting encoders send); the decoder reads the header itself too.
func av1Config(_ seqObu: Data) -> (width: Int32, height: Int32, av1C: Data)? {
    let b = [UInt8](seqObu)
    guard !b.isEmpty else { return nil }
    var p = 1 + ((b[0] & 0x04) != 0 ? 1 : 0)
    if b[0] & 0x02 != 0 { while p < b.count, b[p] & 0x80 != 0 { p += 1 }; p += 1 }
    var bit = p * 8
    func read(_ n: Int) -> Int? {
        var v = 0
        for _ in 0..<n {
            guard bit / 8 < b.count else { return nil }
            v = v << 1 | Int((b[bit / 8] >> (7 - UInt8(bit % 8))) & 1)
            bit += 1
        }
        return v
    }
    func uvlc() -> Int? {
        var zeros = 0
        while let x = read(1), x == 0 { zeros += 1; if zeros > 32 { return nil } }
        return zeros >= 32 ? nil : (read(zeros) ?? 0) + (1 << zeros) - 1
    }
    guard let profile = read(3), read(1) != nil, let reduced = read(1) else { return nil }
    var level = 0, tier = 0
    if reduced == 1 {
        guard let l = read(5) else { return nil }
        level = l
    } else {
        guard let timing = read(1) else { return nil }
        var decoderModel = 0, delayLength = 0
        if timing == 1 {
            guard read(32) != nil, read(32) != nil, let equal = read(1) else { return nil }
            if equal == 1 { guard uvlc() != nil else { return nil } }
            guard let dm = read(1) else { return nil }
            decoderModel = dm
            if dm == 1 {
                guard let d = read(5), read(32) != nil, read(5) != nil, read(5) != nil else { return nil }
                delayLength = d + 1
            }
        }
        guard let displayDelay = read(1), let points = read(5) else { return nil }
        for i in 0...points {
            guard read(12) != nil, let l = read(5) else { return nil }
            var t = 0
            if l > 7 { guard let x = read(1) else { return nil }; t = x }
            if i == 0 { level = l; tier = t }
            if decoderModel == 1 {
                guard let present = read(1) else { return nil }
                if present == 1 { guard read(delayLength) != nil, read(delayLength) != nil, read(1) != nil else { return nil } }
            }
            if displayDelay == 1 {
                guard let present = read(1) else { return nil }
                if present == 1 { guard read(4) != nil else { return nil } }
            }
        }
    }
    guard let wBits = read(4), let hBits = read(4), let w = read(wBits + 1), let h = read(hBits + 1) else { return nil }
    var av1C = Data([0x81, UInt8(profile << 5 | level), UInt8(tier << 7 | 0b0000_1100), 0])
    av1C.append(seqObu)
    return (Int32(w + 1), Int32(h + 1), av1C)
}

/// H.264, HEVC or AV1 access units as sample buffers for AVSampleBufferDisplayLayer, which decodes them.
final class H264 {
    var format: CMVideoFormatDescription?
    /// The cast is HEVC (two-byte NAL headers; VPS, SPS and PPS), not H.264.
    var hevc = false {
        didSet { if hevc != oldValue { format = nil } }
    }
    /// The cast is AV1 (temporal units of OBUs; the sequence header makes the format).
    var av1 = false {
        didSet { if av1 != oldValue { format = nil } }
    }

    /// An AV1 temporal unit as a sample: its OBUs as they come, less temporal delimiters.
    private func av1Sample(_ tu: Data, ptsUs: Int64, immediately: Bool) -> CMSampleBuffer? {
        let obus = av1Obus(tu)
        if let seq = obus.first(where: { $0.0 == 1 })?.1, let config = av1Config(seq) {
            var fd: CMVideoFormatDescription?
            let atoms: [String: Any] = ["av1C": config.av1C]
            let ext = [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String: atoms] as CFDictionary
            if CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_AV1, width: config.width, height: config.height, extensions: ext, formatDescriptionOut: &fd) == noErr {
                format = fd
            }
        }
        guard format != nil else { return nil }
        var data = Data()
        for (kind, obu) in obus where kind != 2 { data.append(obu) }
        return wrap(data, ptsUs: ptsUs, immediately: immediately)
    }

    private func kind(_ u: Data) -> UInt8 {
        let b = u[u.startIndex]
        return hevc ? (b >> 1) & 0x3F : b & 0x1F
    }

    /// A sample buffer for one access unit, taking new SPS/PPS into the format. `immediately`: shown as it arrives;
    /// otherwise at `ptsUs` on the layer's clock (microseconds since 1970).
    func sample(_ au: Data, ptsUs: Int64, immediately: Bool) -> CMSampleBuffer? {
        if av1 { return av1Sample(au, ptsUs: ptsUs, immediately: immediately) }
        let units = nalUnits(au)
        if hevc {
            let vps = units.first { kind($0) == 32 }
            let sps = units.first { kind($0) == 33 }
            let pps = units.first { kind($0) == 34 }
            if let vps, let sps, let pps {
                var fd: CMVideoFormatDescription?
                let status = vps.withUnsafeBytes { v in sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
                    let ptrs = [v.bindMemory(to: UInt8.self).baseAddress!, s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                    let sizes = [vps.count, sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: 3, parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &fd)
                } } }
                if status == noErr { format = fd }
            }
        }
        let sps = hevc ? nil : units.first { kind($0) == 7 }
        let pps = hevc ? nil : units.first { kind($0) == 8 }
        if let sps, let pps {
            var fd: CMVideoFormatDescription?
            let status = sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
                let ptrs = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: ptrs, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fd)
            } }
            if status == noErr { format = fd }
        }
        guard let format else { return nil }
        var avcc = Data()
        // Parameter sets and delimiters stay out of the samples (they are in the format).
        let skip: [UInt8] = hevc ? [32, 33, 34, 35] : [7, 8, 9]
        for u in units where !skip.contains(kind(u)) {
            withUnsafeBytes(of: UInt32(u.count).bigEndian) { avcc.append(contentsOf: $0) }
            avcc.append(u)
        }
        guard !avcc.isEmpty else { return nil }
        return wrap(avcc, ptsUs: ptsUs, immediately: immediately)
    }

    /// A sample buffer holding `avcc` in the current format.
    private func wrap(_ avcc: Data, ptsUs: Int64, immediately: Bool) -> CMSampleBuffer? {
        guard let format, !avcc.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: avcc.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: avcc.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
        _ = avcc.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count) }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: ptsUs, timescale: 1_000_000), decodeTimeStamp: .invalid)
        var size = avcc.count
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr, let sb else { return nil }
        if immediately, let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }
}
