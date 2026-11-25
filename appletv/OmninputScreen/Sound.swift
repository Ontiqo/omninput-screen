import AVFoundation

/// The cast's sound (odp L4 PCM: 16-bit, 48 kHz stereo, 10 ms a frame), each frame played at its time.
final class Sound {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    private let queue = DispatchQueue(label: "sound")

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
        player.play()
    }

    /// `playAtUs`: this computer's clock, microseconds since 1970 (0: now).
    func push(_ pcm: Data, playAtUs: Int64) {
        queue.async {
            if playAtUs > 0 {
                let now = nowUs()
                // Too late to be in step: skipped. Early: waits until it's due (less the output's own buffer).
                if now > playAtUs + 100_000 { return }
                let wait = playAtUs - now - 40_000
                if wait > 0 { usleep(useconds_t(min(wait, 500_000))) }
            }
            let frames = pcm.count / 4
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            pcm.withUnsafeBytes { raw in
                let s = raw.bindMemory(to: Int16.self)
                let (l, r) = (buffer.floatChannelData![0], buffer.floatChannelData![1])
                for i in 0..<frames {
                    l[i] = Float(Int16(littleEndian: s[i * 2])) / 32768
                    r[i] = Float(Int16(littleEndian: s[i * 2 + 1])) / 32768
                }
            }
            self.player.scheduleBuffer(buffer, completionHandler: nil)
        }
    }

    func stop() {
        player.stop()
        engine.stop()
    }
}
