import SwiftUI

/// Long plain text, for logs and files. AppKit's text view stays fast at a hundred thousand lines and lets you select across them.
struct TextPane: NSViewRepresentable {
    let lines: [LogText.Line]
    var paint: [Paint] = []
    /// Starts at the first error instead of the top.
    var findError = false
    @Environment(\.codeSize) private var size
    private var font: NSFont { .monospacedSystemFont(ofSize: size, weight: .regular) }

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
        guard let view = scroll.documentView as? NSTextView else { return }
        let known = context.coordinator, resized = known.size != size
        known.size = size
        guard known.shown != lines else { if resized { resize(view) }; return }
        known.shown = lines
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let whole = NSMutableAttributedString(), plain: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(Palette.mist.opacity(0.82))]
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

    /// The text stays, only its size changes, and the line at the top stays there.
    private func resize(_ view: NSTextView) {
        guard let text = view.textStorage else { return }
        // In the empty space above the first line, AppKit answers with the last one.
        let inset = view.textContainerInset, top = view.visibleRect.minY
        let first = view.characterIndexForInsertion(at: NSPoint(x: inset.width, y: max(top, inset.height) + 1))
        text.addAttribute(.font, value: font, range: NSRange(location: 0, length: text.length))
        guard top > 0, let window = view.window, let clip = view.enclosingScrollView?.contentView else { return }
        // Far away the heights are only estimates. Once the line is in sight it is known where it is.
        view.scrollRangeToVisible(NSRange(location: first, length: 0))
        let line = view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: NSRange(location: first, length: 0), actualRange: nil)), from: nil)
        clip.scroll(to: NSPoint(x: 0, y: min(line.minY, max(0, view.frame.height - clip.bounds.height))))
        view.enclosingScrollView?.reflectScrolledClipView(clip)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var shown: [LogText.Line]?, size: Double? }
}
