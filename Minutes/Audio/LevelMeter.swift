import AVFoundation

/// Input level for the meters in the recording view. Written from audio
/// threads, read from the UI, so it is guarded by a lock.
final class LevelMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var level: Float = 0

    /// 0 (silence) to 1 (loud).
    var value: Float { lock.withLock { level } }

    func reset() { lock.withLock { level = 0 } }

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let frames = Int(buffer.frameLength)
        let format = buffer.format
        // Interleaved audio keeps all channels in the first pointer.
        let pointers = format.isInterleaved ? 1 : Int(format.channelCount)
        let samplesPerPointer = format.isInterleaved ? frames * Int(format.channelCount) : frames

        var sum: Float = 0
        for p in 0..<pointers {
            let samples = data[p]
            for i in 0..<samplesPerPointer {
                let s = samples[i]
                sum += s * s
            }
        }
        let rms = sqrt(sum / Float(max(1, pointers * samplesPerPointer)))
        let decibels = 20 * log10(max(rms, 0.000_001))
        let normalized = min(1, max(0, (decibels + 55) / 55))
        lock.withLock { level = max(normalized, level * 0.75) }
    }
}
