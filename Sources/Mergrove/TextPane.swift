import SwiftUI

/// Long plain text, for logs and files. AppKit's text view stays fast at a hundred thousand lines and lets you select across them.
struct TextPane: NSViewRepresentable {
    let lines: [LogText.Line]
    var paint: [Paint] = []
    /// Starts at the first error instead of the top.
    var findError = false

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 18, height: 14)
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.selectedTextAttributes = [.backgroundColor: NSColor(Palette.deep), .foregroundColor: NSColor(Palette.onDeep)]
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.shown != lines, let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.shown = lines
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        let whole = NSMutableAttributedString(), plain: [NSAttributedString.Key: Any] = [.font: mono, .paragraphStyle: paragraph, .foregroundColor: NSColor(Palette.mist.opacity(0.82))]
        var firstError: Int?
        for line in lines {
            var style = plain
            if line.isError {
                style[.foregroundColor] = NSColor(Palette.red)
                if firstError == nil { firstError = whole.length }
            } else if line.isHeading { style[.foregroundColor] = NSColor(Palette.blue) }
            whole.append(NSAttributedString(string: line.text + "\n", attributes: style))
        }
        let colors = Dictionary(uniqueKeysWithValues: Paint.Kind.allCases.map { ($0, NSColor($0.color)) })
        for piece in paint where piece.end <= whole.length { whole.addAttribute(.foregroundColor, value: colors[piece.kind]!, range: NSRange(location: piece.start, length: piece.end - piece.start)) }
        view.textStorage?.setAttributedString(whole)
        let target = findError ? firstError : nil
        DispatchQueue.main.async {
            guard let target else { view.scroll(.zero); return }
            // Far enough past the error that it lands mid-pane, with what led up to it above.
            view.scrollRangeToVisible(NSRange(location: 0, length: 0))
            view.scrollRangeToVisible(NSRange(location: target, length: 1))
            if let clip = view.enclosingScrollView?.contentView {
                let y = min(clip.bounds.origin.y + clip.bounds.height * 0.4, max(0, view.frame.height - clip.bounds.height))
                clip.scroll(to: NSPoint(x: 0, y: y))
                view.enclosingScrollView?.reflectScrolledClipView(clip)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var shown: [LogText.Line]? }
}
