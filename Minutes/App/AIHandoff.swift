import AppKit
import SwiftUI

/// The AI services a transcript can be opened in.
///
/// Where a service accepts a prompt in its address, the transcript is typed
/// straight into its message box (nothing is sent until you press Return).
/// The transcript is always copied to the clipboard as well; when it is too
/// long for an address, or the service has no such address, you paste it
/// with ⌘V and a notice says so.
enum AIDestination: String, CaseIterable, Identifiable, Sendable {
    case claude
    case chatGPT
    case gemini
    case perplexity

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        case .perplexity: "Perplexity"
        }
    }

    /// Claude's desktop app is used when it is installed.
    static var claudeAppInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
    }

    /// The address that opens a new chat with `prompt` typed in, if the
    /// service has one and the prompt fits.
    func prefillURL(_ prompt: String) -> URL? {
        let encoded = AIHandoff.encode(prompt)
        switch self {
        case .claude:
            // Claude's desktop app accepts up to 14,336 characters.
            if Self.claudeAppInstalled {
                guard prompt.count <= 14_336 else { return nil }
                return URL(string: "claude://claude.ai/new?q=\(encoded)")
            }
            guard encoded.count <= AIHandoff.webAddressLimit else { return nil }
            return URL(string: "https://claude.ai/new?q=\(encoded)")
        case .chatGPT:
            // Undocumented, but types the prompt in without sending it.
            guard encoded.count <= AIHandoff.webAddressLimit else { return nil }
            return URL(string: "https://chatgpt.com/?q=\(encoded)")
        case .gemini, .perplexity:
            // Gemini has no official way to pass text in; Perplexity's runs a
            // search at once, which is the wrong thing for a transcript.
            return nil
        }
    }

    /// A new, empty chat.
    var newChatURL: URL {
        switch self {
        case .claude:
            URL(string: Self.claudeAppInstalled ? "claude://claude.ai/new" : "https://claude.ai/new")!
        case .chatGPT: URL(string: "https://chatgpt.com/")!
        case .gemini: URL(string: "https://gemini.google.com/app")!
        case .perplexity: URL(string: "https://www.perplexity.ai/")!
        }
    }
}

enum AIHandoff {
    /// Typed into Claude before the transcript, e.g. a skill's slash command.
    /// Empty by default; set it in Settings.
    static let defaultClaudeCommand = ""
    /// Long web addresses are refused by some servers; stay well below.
    static let webAddressLimit = 8_000

    /// What is handed over: a line saying what the transcript is, then the
    /// transcript with speaker labels.
    static func body(for recording: Recording, languageName: String) -> String {
        let date = recording.createdAt.formatted(
            .dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
        var intro = "Transcript of “\(recording.title)”, recorded on \(date) "
            + "(\(Recording.shortDuration(recording.duration)), \(languageName)). "
            + "It was made automatically by speech recognition, so some words may be wrong."
        if recording.showsSpeakers {
            intro += " “Me” is my microphone; “Others” is the other side of the call."
        }
        return intro + "\n\n" + recording.plainTranscript
    }

    /// Opens `destination` with the transcript. Returns the notice to show,
    /// if the user has to paste.
    @MainActor
    static func open(_ body: String, in destination: AIDestination, command: String) -> String? {
        // A slash command only works typed into Claude's message box, not
        // inside pasted text, and means nothing to the other services.
        let command = destination == .claude ? command.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let full = command.isEmpty ? body : command + "\n\n" + body

        if let url = destination.prefillURL(full) {
            copy(full)
            NSWorkspace.shared.open(url)
            return nil
        }

        copy(body)
        if !command.isEmpty, let url = destination.prefillURL(command + "\n\n") {
            NSWorkspace.shared.open(url)
            return "The command is typed in. Press ⌘V in \(destination.name) to add the transcript."
        }
        NSWorkspace.shared.open(destination.newChatURL)
        return "The transcript is on the clipboard. Press ⌘V in \(destination.name) to paste it."
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Percent-encodes everything but letters, digits and -._~ so that
    /// spaces, "+" and "&" arrive as written.
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// A short notice at the top of the screen, above whichever app is in front,
/// that goes away by itself. Used to say "press ⌘V".
@MainActor
final class HandoffNotice {
    static let shared = HandoffNotice()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(_ message: String) {
        hideTask?.cancel()
        panel?.orderOut(nil)

        let content = NSHostingView(rootView: NoticeView(message: message))
        let size = content.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 16))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
            self?.panel = nil
        }
    }

    private struct NoticeView: View {
        let message: String

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard")
                    .foregroundStyle(.secondary)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: 460)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
        }
    }
}
