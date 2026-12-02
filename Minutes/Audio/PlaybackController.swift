import AVFoundation
import Observation

/// Plays a recording's microphone and system-audio tracks together.
@MainActor
@Observable
final class PlaybackController {
    private(set) var isPlaying = false
    private(set) var isReady = false
    private(set) var duration: TimeInterval = 0
    var currentTime: TimeInterval = 0
    var isScrubbing = false

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    /// Each file is placed at its start time, so the parts of a paused and
    /// resumed recording play one after the other.
    func load(_ files: [(url: URL, start: TimeInterval)]) async {
        unload()
        let composition = AVMutableComposition()
        var longest = CMTime.zero
        for file in files where FileManager.default.fileExists(atPath: file.url.path) {
            let asset = AVURLAsset(url: file.url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let length = try? await asset.load(.duration),
                  length.seconds > 0,
                  let target = composition.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            let start = CMTime(seconds: file.start, preferredTimescale: 600)
            try? target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: track, at: start)
            if start + length > longest { longest = start + length }
        }
        guard longest.seconds > 0 else { return }

        let item = AVPlayerItem(asset: composition)
        let player = AVPlayer(playerItem: item)
        self.player = player
        duration = longest.seconds
        isReady = true

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                self.currentTime = time.seconds
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPlaying = false
                self.player?.seek(to: .zero)
                self.currentTime = 0
            }
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            player.play()
        }
        isPlaying.toggle()
    }

    func seek(to time: TimeInterval, play: Bool = false) {
        guard let player else { return }
        let clamped = min(max(0, time), duration)
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        if play, !isPlaying {
            player.play()
            isPlaying = true
        }
    }

    func unload() {
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        player = nil
        isPlaying = false
        isReady = false
        currentTime = 0
        duration = 0
    }
}
