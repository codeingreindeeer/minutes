import AppKit
import Foundation

/// A version of Minutes published on GitHub.
struct AppRelease: Sendable, Equatable {
    var version: String
    var notes: String
    var pageURL: URL
}

enum UpdateError: LocalizedError {
    case unexpectedResponse(Int)

    var errorDescription: String? {
        switch self {
        case .unexpectedResponse(403), .unexpectedResponse(429):
            "GitHub is limiting requests right now. Try again later."
        case let .unexpectedResponse(status):
            "GitHub answered with an unexpected response (\(status))."
        }
    }
}

/// Looks for a newer version of Minutes among the GitHub releases, once a day
/// and from Minutes > Check for Updates…, and asks whether to download it.
/// Download opens the release page; nothing is downloaded or installed
/// without the user.
///
/// The request only asks GitHub for the latest release. Nothing about the
/// recordings, the settings or the Mac is sent.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    /// Check once a day without being asked.
    var checksAutomatically: Bool {
        get { storedChecksAutomatically }
        set {
            storedChecksAutomatically = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.automatic)
            if newValue { Task { await checkIfDue() } }
        }
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var storedChecksAutomatically: Bool
    @ObservationIgnored private var timer: Timer?
    /// Found by the automatic check while recording; asked about afterwards.
    @ObservationIgnored private var pending: AppRelease?
    @ObservationIgnored private var isChecking = false

    private enum Keys {
        static let automatic = "checkForUpdates"
        static let lastCheck = "lastUpdateCheck"
        static let skipped = "skippedUpdateVersion"
        /// "owner/name" of the GitHub repository, from Info.plist. In a debug
        /// build a launch argument (-MinutesUpdateRepository owner/name)
        /// overrides it, for testing against another repository's releases.
        /// Not in a release: any program can write to the app's defaults, and
        /// could send the user to a false version of Minutes.
        static let repository = "MinutesUpdateRepository"
    }

    private static let interval: TimeInterval = 24 * 60 * 60

    private init() {
        storedChecksAutomatically = UserDefaults.standard.object(forKey: Keys.automatic) as? Bool ?? true
    }

    private var repository: String? {
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: Keys.repository) { return other }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: Keys.repository) as? String
    }

    /// Starts the daily check. Called once, at launch.
    func start() {
        guard timer == nil else { return }
        // Hourly, so a Minutes that stays open for days, or a Mac that slept
        // through the time, still checks about once a day.
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { _ in
            Task { @MainActor in await UpdateChecker.shared.checkIfDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task {
            try? await Task.sleep(for: .seconds(10))
            await checkIfDue()
        }
    }

    /// The automatic check: at most once a day, and silent unless there is
    /// a newer version the user hasn't skipped.
    func checkIfDue() async {
        guard checksAutomatically, !isChecking else { return }
        let last = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.interval else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let release = try await latestRelease()
            UserDefaults.standard.set(Date(), forKey: Keys.lastCheck)
            guard let release, Self.isNewer(release.version, than: currentVersion),
                  release.version != UserDefaults.standard.string(forKey: Keys.skipped)
            else { return }
            pending = release
            showPendingIfIdle()
        } catch {
            NSLog("Minutes: couldn't check for updates: \(error.localizedDescription)")
        }
    }

    /// Minutes > Check for Updates…: always says what it found, also a
    /// version that was skipped before.
    func checkNow() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let release = try await latestRelease()
            UserDefaults.standard.set(Date(), forKey: Keys.lastCheck)
            if let release, Self.isNewer(release.version, than: currentVersion) {
                pending = nil
                ask(about: release)
            } else {
                inform("Minutes is up to date", "Version \(currentVersion) is the newest.")
            }
        } catch {
            inform("Couldn't check for updates", error.localizedDescription)
        }
    }

    /// Asks about an update the automatic check found, unless a recording is
    /// going on: then it waits until the recording is paused or finished.
    func showPendingIfIdle() {
        guard let release = pending, !AppModel.shared.isRecording else { return }
        pending = nil
        ask(about: release)
    }

    // MARK: - Asking

    private func ask(about release: AppRelease) {
        let alert = NSAlert()
        alert.messageText = "Minutes \(release.version) is available"
        var message = "You have version \(currentVersion). Download the new version from GitHub "
            + "and replace this copy of Minutes with it. Your recordings are kept."
        if !release.notes.isEmpty { message += "\n\nWhat's new:\n" + Self.preview(of: release.notes) }
        alert.informativeText = message
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(release.pageURL)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(release.version, forKey: Keys.skipped)
        default:
            break
        }
    }

    private func inform(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }

    /// The start of the release notes; the rest is on the release page.
    /// (The alert opened a scrolling view of them halfway down, so they are
    /// part of its text instead.)
    nonisolated static func preview(of notes: String, lines maxLines: Int = 8, characters: Int = 600) -> String {
        var kept: [Substring] = []
        var count = 0
        for line in notes.split(separator: "\n", omittingEmptySubsequences: false) {
            if kept.count == maxLines || count + line.count > characters { break }
            kept.append(line)
            count += line.count + 1
        }
        if kept.isEmpty { kept = [notes.prefix(characters)] }
        let preview = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return preview.count < notes.count ? preview + "\n…and more on the release page." : preview
    }

    // MARK: - GitHub

    private struct GitHubRelease: Decodable {
        var tagName: String
        var htmlURL: URL
        var body: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case body
        }
    }

    /// The newest published release (not drafts or pre-releases), or nil if
    /// nothing has been released yet.
    private func latestRelease() async throws -> AppRelease? {
        guard let repository,
              let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
        else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Minutes/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw UpdateError.unexpectedResponse(status) }

        let latest = try JSONDecoder().decode(GitHubRelease.self, from: data)
        // The page is opened in the browser, so only one on GitHub will do.
        guard latest.htmlURL.scheme == "https", latest.htmlURL.host() == "github.com" else {
            throw URLError(.badServerResponse)
        }
        let version = latest.tagName.hasPrefix("v") ? String(latest.tagName.dropFirst()) : latest.tagName
        return AppRelease(version: version, notes: Self.plainNotes(latest.body ?? ""), pageURL: latest.htmlURL)
    }

    /// Release notes are Markdown. Shown as plain text: links, bold and
    /// heading marks removed, list items as bullets.
    nonisolated static func plainNotes(_ markdown: String) -> String {
        let inline = (try? AttributedString(
            markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            .map { String($0.characters) } ?? markdown
        return inline
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                String(line)
                    .replacing(/^#{1,6}\s+/, with: "")
                    .replacing(/^\s*[*-]\s+/, with: "• ")
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Compares versions number by number: 1.10 is newer than 1.9, and 1.1
    /// is the same as 1.1.0.
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = numbers(candidate), b = numbers(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private nonisolated static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
}

