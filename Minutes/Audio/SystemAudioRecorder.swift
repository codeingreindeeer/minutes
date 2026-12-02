import AVFoundation
import CoreAudio

/// Records the sound every other app plays (Zoom, Teams, Meet, a browser…)
/// with a Core Audio process tap. macOS asks once for "System Audio Recording"
/// permission; until it is given, the tap delivers silence or nothing.
final class SystemAudioRecorder: @unchecked Sendable {
    let level = LevelMeter()
    /// What arrived, to tell the user when nothing did.
    let stats = CaptureStats()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var writer: MonoAudioWriter?
    private let queue = DispatchQueue(label: "io.github.codeingreindeeer.Minutes.system-audio", qos: .userInitiated)

    func start(writingTo url: URL) throws {
        do {
            try startCapture(writingTo: url)
        } catch {
            stop()
            throw error
        }
    }

    private func startCapture(writingTo url: URL) throws {
        // Tap everything except Minutes itself, so playing back an old
        // recording during a meeting doesn't end up in the new one.
        let ownProcess = AudioObjectID.processObject(for: getpid())
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: ownProcess.map { [$0] } ?? [])
        description.uuid = UUID()
        description.name = "Minutes"
        description.isPrivate = true

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "start capturing sound from other apps")
        tapID = tap

        let outputDevice: AudioDeviceID = try AudioObjectID.systemObject.read(
            kAudioHardwarePropertyDefaultSystemOutputDevice, initial: AudioDeviceID(kAudioObjectUnknown))
        let outputUID = try outputDevice.readString(kAudioDevicePropertyDeviceUID)

        let streamDescription: AudioStreamBasicDescription = try tapID.read(
            kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
        let layout = TapLayout(streamDescription)
        guard layout.isSupported,
              let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: streamDescription.mSampleRate,
                channels: 1, interleaved: false)
        else { throw CoreAudioError.unsupportedFormat }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Minutes Recorder",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "set up audio capture")
        aggregateID = device

        let writer = try MonoAudioWriter(url: url, sampleRate: streamDescription.mSampleRate)
        self.writer = writer
        let level = self.level
        let stats = self.stats

        // The buffers are read channel by channel rather than trusting that
        // they match the tap's reported format exactly; a mismatch used to
        // drop every buffer without a sound.
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, _, _, _ in
            guard let buffer = layout.monoBuffer(from: input, format: monoFormat) else {
                stats.record(frames: 0, peak: 0)
                return
            }
            stats.record(frames: Int(buffer.frameLength), peak: buffer.peak)
            level.process(buffer)
            writer.write(buffer)
        }, "set up audio capture")

        try check(AudioDeviceStart(aggregateID, procID), "start capturing sound from other apps")
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)

        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = AudioObjectID(kAudioObjectUnknown)

        queue.sync {}  // let a callback that is already running finish
        writer?.close()
        writer = nil
        level.reset()
        NSLog("Minutes: system audio %@", stats.summary)
    }
}

/// Counts what the system-audio tap delivered during one part.
final class CaptureStats: @unchecked Sendable {
    private let lock = NSLock()
    private var callbacks = 0
    private var frames = 0
    private var peak: Float = 0

    func record(frames newFrames: Int, peak newPeak: Float) {
        lock.withLock {
            callbacks += 1
            frames += newFrames
            peak = max(peak, newPeak)
        }
    }

    /// Nothing arrived, or only exact digital silence: no call was playing,
    /// or macOS isn't letting Minutes hear other apps.
    var heardNothing: Bool { lock.withLock { frames == 0 || peak == 0 } }

    var summary: String {
        lock.withLock { "callbacks \(callbacks), frames \(frames), peak \(peak)" }
    }
}

/// How the tap's samples are laid out, and turning a callback's buffers into
/// one mono buffer.
struct TapLayout: Sendable {
    let channels: Int
    let bytesPerSample: Int
    let isFloat: Bool

    init(_ description: AudioStreamBasicDescription) {
        channels = max(1, Int(description.mChannelsPerFrame))
        bytesPerSample = Int(description.mBitsPerChannel) / 8
        isFloat = description.mFormatFlags & kAudioFormatFlagIsFloat != 0
    }

    var isSupported: Bool {
        (isFloat && bytesPerSample == 4) || (!isFloat && (bytesPerSample == 2 || bytesPerSample == 4))
    }

    /// Mixes the tap's channels down to mono. The tap's channels are the last
    /// ones in the list; any before them belong to the output device (a
    /// headset's microphone, for example) and are left out.
    func monoBuffer(from list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        var sources: [(data: UnsafeRawPointer, stride: Int, offset: Int, frames: Int)] = []
        for buffer in buffers {
            guard let data = buffer.mData, buffer.mNumberChannels > 0 else { continue }
            let count = Int(buffer.mNumberChannels)
            let frames = Int(buffer.mDataByteSize) / (count * bytesPerSample)
            for channel in 0..<count {
                sources.append((UnsafeRawPointer(data), count, channel, frames))
            }
        }
        let used = sources.suffix(channels)
        guard let frames = used.map(\.frames).min(), frames > 0,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let mono = output.floatChannelData?[0]
        else { return nil }
        output.frameLength = AVAudioFrameCount(frames)
        mono.update(repeating: 0, count: frames)

        for source in used {
            for i in 0..<frames {
                let index = i * source.stride + source.offset
                let sample: Float
                if isFloat {
                    sample = source.data.loadUnaligned(fromByteOffset: index * 4, as: Float.self)
                } else if bytesPerSample == 2 {
                    sample = Float(source.data.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)) / 32_768
                } else {
                    sample = Float(source.data.loadUnaligned(fromByteOffset: index * 4, as: Int32.self)) / 2_147_483_648
                }
                mono[i] += sample
            }
        }
        let scale = 1 / Float(used.count)
        for i in 0..<frames { mono[i] *= scale }
        return output
    }
}

extension AVAudioPCMBuffer {
    /// Loudest sample in the first channel.
    var peak: Float {
        guard let samples = floatChannelData?[0] else { return 0 }
        var loudest: Float = 0
        for i in 0..<Int(frameLength) { loudest = max(loudest, abs(samples[i])) }
        return loudest
    }
}

// MARK: - Core Audio helpers

enum CoreAudioError: LocalizedError {
    case status(OSStatus, String)
    case unsupportedFormat

    var errorDescription: String? {
        switch self {
        case let .status(code, action): "Couldn't \(action) (Core Audio error \(code))."
        case .unsupportedFormat: "The system audio format isn't supported."
        }
    }
}

private func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw CoreAudioError.status(status, action) }
}

extension AudioObjectID {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    func read<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, initial: T) throws -> T {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "read an audio setting")
        return value
    }

    func readString(_ selector: AudioObjectPropertySelector) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        try check(AudioObjectGetPropertyData(self, &address, 0, nil, &size, &value), "read the audio device")
        guard let value else { throw CoreAudioError.status(-1, "read the audio device") }
        return value.takeRetainedValue() as String
    }

    static func processObject(for pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            systemObject, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
