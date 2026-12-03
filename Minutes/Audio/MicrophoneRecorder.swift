import AVFoundation

enum RecorderError: LocalizedError {
    case noMicrophone

    var errorDescription: String? {
        switch self {
        case .noMicrophone: "No microphone is available."
        }
    }
}

/// Records the default input device to a mono .m4a file.
final class MicrophoneRecorder: @unchecked Sendable {
    let level = LevelMeter()
    private let engine = AVAudioEngine()
    private var writer: MonoAudioWriter?
    private var configurationObserver: NSObjectProtocol?
    private let mute = MuteSwitch()

    /// While muted, the file gets silence of the same length instead of what
    /// the microphone hears. The recording carries on, so the microphone and
    /// the other apps' track stay in step.
    var isMuted: Bool {
        get { mute.isOn }
        set {
            mute.isOn = newValue
            if newValue { level.reset() }
        }
    }

    func start(writingTo url: URL) throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noMicrophone }

        writer = try MonoAudioWriter(url: url, sampleRate: format.sampleRate)
        installTap()

        // The engine stops when the input device changes (a headset is plugged
        // in, AirPods connect). Pick up the new device and keep recording.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.restart()
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer?.close()
        writer = nil
        level.reset()
    }

    private func installTap() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        let level = self.level
        let writer = self.writer
        let mute = self.mute
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            if mute.isOn {
                writer?.write(buffer, silenced: true)
            } else {
                level.process(buffer)
                writer?.write(buffer)
            }
        }
    }

    private func restart() {
        guard writer != nil else { return }
        engine.inputNode.removeTap(onBus: 0)
        installTap()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            NSLog("Minutes: couldn't restart the microphone after a device change: \(error)")
        }
    }
}

/// Whether the microphone is muted. Set from the UI, read on the audio thread.
private final class MuteSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false

    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}
