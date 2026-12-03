import AVFoundation

/// Writes incoming audio to a mono AAC (.m4a) file, about 29 MB per hour.
/// Any channel count is mixed down; a changed sample rate (for example after
/// switching to a headset mid-meeting) is converted to the file's rate.
final class MonoAudioWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private let fileFormat: AVAudioFormat
    private var converter: AVAudioConverter?

    init(url: URL, sampleRate: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000,
        ]
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        self.file = file
        self.fileFormat = file.processingFormat
    }

    /// Writes `buffer`, or silence of the same length when `silenced` is true.
    func write(_ buffer: AVAudioPCMBuffer, silenced: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard let file, buffer.frameLength > 0, let mono = Self.downmix(buffer) else { return }
        if silenced, let samples = mono.floatChannelData?[0] {
            samples.update(repeating: 0, count: Int(mono.frameLength))
        }
        do {
            if mono.format.sampleRate == fileFormat.sampleRate {
                try file.write(from: mono)
            } else if let converted = resample(mono) {
                try file.write(from: converted)
            }
        } catch {
            NSLog("Minutes: couldn't write audio: \(error)")
        }
    }

    /// Finishes the file. Nothing is written after this.
    func close() {
        lock.lock()
        defer { lock.unlock() }
        file?.close()
        file = nil
    }

    static func downmix(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData,
              let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate,
                channels: 1, interleaved: false),
              let output = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let destination = output.floatChannelData?[0]
        else { return nil }

        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        output.frameLength = buffer.frameLength

        if channels == 1 {
            destination.update(from: source[0], count: frames)
        } else if buffer.format.isInterleaved {
            let samples = source[0]
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += samples[i * channels + c] }
                destination[i] = sum / Float(channels)
            }
        } else {
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += source[c][i] }
                destination[i] = sum / Float(channels)
            }
        }
        return output
    }

    private func resample(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter?.inputFormat.sampleRate != input.format.sampleRate {
            converter = AVAudioConverter(from: input.format, to: fileFormat)
        }
        guard let converter else { return nil }
        let ratio = fileFormat.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: capacity) else { return nil }

        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}
