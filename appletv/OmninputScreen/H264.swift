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

/// H.264 or HEVC access units as sample buffers for AVSampleBufferDisplayLayer, which decodes them.
final class H264 {
    var format: CMVideoFormatDescription?
    /// The cast is HEVC (two-byte NAL headers; VPS, SPS and PPS), not H.264.
    var hevc = false {
        didSet { if hevc != oldValue { format = nil } }
    }

    private func kind(_ u: Data) -> UInt8 {
        let b = u[u.startIndex]
        return hevc ? (b >> 1) & 0x3F : b & 0x1F
    }

    /// A sample buffer for one access unit, taking new SPS/PPS into the format. `immediately`: shown as it arrives;
    /// otherwise at `ptsUs` on the layer's clock (microseconds since 1970).
    func sample(_ au: Data, ptsUs: Int64, immediately: Bool) -> CMSampleBuffer? {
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
