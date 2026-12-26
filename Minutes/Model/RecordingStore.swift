import Foundation
import Observation

/// Keeps every recording in its own folder under
/// ~/Library/Application Support/Minutes/Recordings/<id>/
/// with a recording.json next to the audio files.
@MainActor
@Observable
final class RecordingStore {
    private(set) var recordings: [Recording] = []
    let rootURL: URL

    @ObservationIgnored private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = support.appendingPathComponent("Minutes/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        recordings = Self.recordings(in: rootURL)
    }

    func folder(for id: UUID) -> URL {
        rootURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func audioURL(_ track: AudioTrack, of id: UUID) -> URL {
        folder(for: id).appendingPathComponent(track.fileName)
    }

    func recording(_ id: UUID) -> Recording? {
        recordings.first { $0.id == id }
    }

    /// Reads every recording in the folder, newest first. The window waits for
    /// this at launch, so the files are read on all cores.
    nonisolated static func recordings(in root: URL) -> [Recording] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var found = [Recording?](repeating: nil, count: folders.count)
        found.withUnsafeMutableBufferPointer { slots in
            nonisolated(unsafe) let slots = slots
            DispatchQueue.concurrentPerform(iterations: folders.count) { index in
                let file = folders[index].appendingPathComponent("recording.json")
                guard let data = try? Data(contentsOf: file) else { return }
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                slots[index] = try? decoder.decode(Recording.self, from: data)
            }
        }
        return found.compactMap { $0 }.sorted { $0.createdAt > $1.createdAt }
    }

    func save(_ recording: Recording) {
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            recordings[index] = recording
        } else {
            recordings.append(recording)
            recordings.sort { $0.createdAt > $1.createdAt }
        }
        write(recording)
    }

    func update(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let index = recordings.firstIndex(where: { $0.id == id }) else { return }
        change(&recordings[index])
        write(recordings[index])
    }

    /// Moves the recording's folder to the Trash, so it can be put back.
    func moveToTrash(_ id: UUID) throws {
        let folder = folder(for: id)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
        recordings.removeAll { $0.id == id }
    }

    /// Deletes a recording that never captured any audio.
    func discardEmpty(_ id: UUID) {
        guard let recording = recording(id), recording.tracks.isEmpty else { return }
        try? FileManager.default.removeItem(at: folder(for: id))
        recordings.removeAll { $0.id == id }
    }

    private func write(_ recording: Recording) {
        let folder = folder(for: recording.id)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try encoder.encode(recording)
            try data.write(to: folder.appendingPathComponent("recording.json"), options: .atomic)
        } catch {
            NSLog("Minutes: couldn't save recording \(recording.id): \(error)")
        }
    }
}
