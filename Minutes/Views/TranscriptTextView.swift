import AppKit
import SwiftUI

/// The transcript as one block of selectable text: select across paragraphs,
/// ⌘F to find, and click a timestamp to play from there.
struct TranscriptTextView: NSViewRepresentable {
    let recording: Recording
    let onSeek: (TimeInterval) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 20, height: 14)
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.delegate = context.coordinator
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.secondaryLabelColor,
            .cursor: NSCursor.pointingHand,
        ]
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onSeek = onSeek
        guard let textView = scrollView.documentView as? NSTextView else { return }
        var hasher = Hasher()
        hasher.combine(recording.segments)
        let key = hasher.finalize()
        guard context.coordinator.renderedKey != key else { return }
        context.coordinator.renderedKey = key
        textView.textStorage?.setAttributedString(Self.attributedTranscript(for: recording))
    }

    static let seekScheme = "minutes-seek"

    static func attributedTranscript(for recording: Recording) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let showSpeakers = recording.showsSpeakers

        let bodyFont = NSFont.systemFont(ofSize: 14)
        let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let speakerFont = NSFont.systemFont(ofSize: 13, weight: .semibold)

        let header = NSMutableParagraphStyle()
        header.paragraphSpacingBefore = 14
        header.paragraphSpacing = 2
        let firstHeader = NSMutableParagraphStyle()
        firstHeader.paragraphSpacing = 2
        let body = NSMutableParagraphStyle()
        body.lineSpacing = 3

        for (index, paragraph) in recording.paragraphs.enumerated() {
            let line = NSMutableAttributedString()
            if let url = URL(string: "\(seekScheme):\(paragraph.start)") {
                line.append(NSAttributedString(string: Recording.clock(paragraph.start), attributes: [
                    .font: timeFont, .link: url, .foregroundColor: NSColor.secondaryLabelColor,
                    .toolTip: "Play from here",
                ]))
            }
            if showSpeakers {
                line.append(NSAttributedString(string: "   "))
                line.append(NSAttributedString(string: paragraph.speaker.label, attributes: [
                    .font: speakerFont,
                    .foregroundColor: paragraph.speaker == .me ? NSColor.controlAccentColor : NSColor.labelColor,
                ]))
            }
            line.append(NSAttributedString(string: "\n"))
            line.addAttribute(
                .paragraphStyle, value: index == 0 ? firstHeader : header,
                range: NSRange(location: 0, length: line.length))
            result.append(line)

            result.append(NSAttributedString(string: paragraph.text + "\n", attributes: [
                .font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: body,
            ]))
        }
        return result
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onSeek: ((TimeInterval) -> Void)?
        var renderedKey: Int?

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let string = (link as? URL)?.absoluteString ?? (link as? String) ?? ""
            let prefix = TranscriptTextView.seekScheme + ":"
            guard string.hasPrefix(prefix), let time = TimeInterval(string.dropFirst(prefix.count)) else {
                return false
            }
            onSeek?(time)
            return true
        }
    }
}
