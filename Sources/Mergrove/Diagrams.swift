import SwiftUI
import WebKit

/// Draws Mermaid diagrams with the copy of Mermaid inside the app. They come from other people's files, so the page
/// that draws them can't reach the network or run any script but ours. Each one ends up as a picture that stays sharp when enlarged.
@MainActor final class Diagrams: NSObject, WKNavigationDelegate {
    static let shared = Diagrams(library: Bundle.main.url(forResource: "mermaid.min", withExtension: "js"))
    private(set) var known: [String: NSImage] = [:]
    private let library: URL?
    private var web: WKWebView?
    private var loading: CheckedContinuation<Void, Never>?
    private var last: Task<NSImage?, Never>?
    private var rest: Task<Void, Never>?

    init(library: URL?) { self.library = library }

    /// Nothing if the text isn't a diagram Mermaid understands. One is drawn at a time.
    func draw(_ source: String) async -> NSImage? {
        if let image = known[source] { return image }
        let before = last
        let job = Task { _ = await before?.value; return await render(source) }
        last = job
        return await job.value
    }

    private func render(_ source: String) async -> NSImage? {
        if let image = known[source] { return image }
        rest?.cancel()
        // The page takes tens of megabytes, so it goes once nothing has needed it for a while.
        defer { rest = Task { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { web = nil } } }
        guard let page = await page(), let size = await layOut(source, in: page), size.count == 2, size[0] > 0, size[1] > 0 else { return nil }
        let config = WKPDFConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: size[0], height: size[1])
        config.allowTransparentBackground = true
        guard let data = try? await page.pdf(configuration: config), let image = NSImage(data: data) else { return nil }
        if known.count > 60 { known.removeAll() }
        known[source] = image
        return image
    }

    private func page() async -> WKWebView? {
        if let web { return web }
        guard let library, let script = try? String(contentsOf: library, encoding: .utf8) else { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let made = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: config)
        made.navigationDelegate = self
        web = made
        await withCheckedContinuation { loading = $0; made.loadHTMLString(Self.html, baseURL: nil) }
        return web
    }

    /// The drawing's width and height. Gives up on one that takes too long, along with the page stuck on it.
    private func layOut(_ source: String, in page: WKWebView) async -> [Double]? {
        await withCheckedContinuation { done in
            var waiting = true
            func finish(_ size: [Double]?) { if waiting { waiting = false; done.resume(returning: size) } }
            page.callAsyncJavaScript(Self.script, arguments: ["source": source], in: nil, in: .defaultClient) { finish((try? $0.get()) as? [Double]) }
            Task { try? await Task.sleep(for: .seconds(12)); if waiting { web = nil; finish(nil) } }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading?.resume(); loading = nil }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { web = nil; loading?.resume(); loading = nil }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    static let html = """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
    <style>html, body { margin: 0; background: transparent } body > svg { position: absolute; left: 0; top: 0 }</style><body></body>
    """

    /// For the parts of a chart, which need telling apart. All are light enough for dark writing.
    static let pigments: [UInt32] = [0x49AEFF, 0xFFAE00, 0x3CC45A, 0xFF8080, 0x2FD9C0, 0xF97EA8, 0xD5DE7B, 0xE6CDB0, 0x7FA38C, 0xA8A8A8]

    static let script = """
    const base = '#101010', mist = '#FAFAFA', lichen = '#A8A8A8', line = '#454545', raised = '#292929', surface = '#1A1A1A', edge = '#6B6B6B', deep = '#005BE7'
    const pigments = [\(pigments.map { "'#" + String(format: "%06X", $0) + "'" }.joined(separator: ", "))]
    const colors = {}
    pigments.forEach((color, i) => {
      Object.assign(colors, { ['pie' + (i + 1)]: color, ['cScale' + i]: color, ['cScaleLabel' + i]: base, ['cScaleInv' + i]: line })
      if (i < 8) Object.assign(colors, { ['git' + i]: color, ['gitBranchLabel' + i]: base, ['gitInv' + i]: mist })
    })
    mermaid.initialize({
      startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true, theme: 'base', look: 'classic',
      fontFamily: '-apple-system, sans-serif',
      secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'maxEdges', 'suppressErrorRendering', 'theme', 'look', 'themeCSS', 'themeVariables', 'fontFamily'],
      themeVariables: {
        darkMode: true, background: base, fontFamily: '-apple-system, sans-serif', fontSize: '14px',
        primaryColor: raised, primaryTextColor: mist, primaryBorderColor: edge, secondaryColor: surface, secondaryTextColor: mist, secondaryBorderColor: line,
        tertiaryColor: surface, tertiaryTextColor: mist, tertiaryBorderColor: line, lineColor: lichen, textColor: mist, titleColor: mist,
        clusterBkg: surface, clusterBorder: line, edgeLabelBackground: base, noteBkgColor: raised, noteTextColor: mist, noteBorderColor: line,
        actorBkg: raised, actorBorder: edge, actorTextColor: mist, actorLineColor: line, signalColor: lichen, signalTextColor: mist,
        labelBoxBkgColor: surface, labelBoxBorderColor: line, labelTextColor: mist, loopTextColor: mist, activationBkgColor: edge, activationBorderColor: edge, sequenceNumberColor: base,
        pieTitleTextColor: mist, pieSectionTextColor: base, pieLegendTextColor: mist, pieStrokeColor: base, pieOuterStrokeColor: base, pieOpacity: 1,
        gridColor: line, sectionBkgColor: surface, altSectionBkgColor: base, taskBkgColor: raised, taskBorderColor: edge, taskTextColor: mist, taskTextOutsideColor: mist, taskTextLightColor: mist, taskTextDarkColor: mist,
        activeTaskBkgColor: deep, doneTaskBkgColor: line, commitLabelColor: mist, commitLabelBackground: surface, ...colors
      }
    })
    document.body.textContent = ''
    const { svg } = await mermaid.render('diagram', source)
    document.body.innerHTML = svg
    const drawing = document.body.querySelector('svg')
    const box = drawing.viewBox.baseVal, pad = 4
    const width = Math.ceil(box.width) + pad * 2, height = Math.ceil(box.height) + pad * 2
    drawing.setAttribute('viewBox', [box.x - pad, box.y - pad, width, height].join(' '))
    drawing.setAttribute('width', width); drawing.setAttribute('height', height)
    Object.assign(drawing.style, { maxWidth: 'none', width: width + 'px', height: height + 'px', background: 'transparent' })

    // Many diagrams give a box a pale fill and leave its text to the theme. Pick ink that shows up on it.
    const light = color => {
      const [r, g, b, a = 1] = (color.match(/[\\d.]+/g) || []).map(Number)
      if (r === undefined || a < 0.4) return null
      const part = v => (v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4
      return 0.2126 * part(r) + 0.7152 * part(g) + 0.0722 * part(b)
    }
    for (const group of drawing.querySelectorAll('g.node, g.cluster, g.statediagram-state')) {
      const shape = [...group.querySelectorAll('rect, polygon, path, circle, ellipse')].find(s => light(getComputedStyle(s).fill) !== null)
      if (!shape) continue
      const back = light(getComputedStyle(shape).fill)
      for (const text of group.querySelectorAll('text, tspan, span, p, div')) {
        const style = getComputedStyle(text), html = !(text instanceof SVGElement), ink = light(html ? style.color : style.fill)
        if (ink === null || (Math.max(ink, back) + 0.05) / (Math.min(ink, back) + 0.05) >= 4) continue
        text.style.setProperty(html ? 'color' : 'fill', back > 0.18 ? base : mist, 'important')
      }
    }
    for (const box of drawing.querySelectorAll('svg[aria-roledescription^=flowchart] .node > rect, .cluster > rect, rect.actor, rect.note')) {
      if (Number(box.getAttribute('rx') || 0) < 7) { box.setAttribute('rx', 7); box.setAttribute('ry', 7) }
    }
    const slices = drawing.querySelectorAll('path.pieCircle')
    drawing.querySelectorAll('text.slice').forEach((text, i) => {
      if (slices[i] && light(getComputedStyle(slices[i]).fill) > 0.3) text.style.setProperty('fill', base, 'important')
    })
    return [width, height]
    """
}

/// A diagram in a page. Click it for a closer look.
struct DiagramView: View {
    let source: String
    @State private var image: NSImage?
    @State private var failed = false
    @State private var enlarged = false

    var body: some View {
        Group {
            if let image = image ?? Diagrams.shared.known[source] {
                Button { enlarged = true } label: {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: min(image.size.width, 740), maxHeight: min(image.size.height, 640), alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain).pointerStyle(.zoomIn).accessibilityLabel("Diagram").accessibilityHint("Opens a larger view")
                .contextMenu {
                    Button("Enlarge") { enlarged = true }
                    Button("Copy Mermaid Source") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(source, forType: .string) }
                }
                .sheet(isPresented: $enlarged) { DiagramSheet(image: image) }
            } else if failed {
                CodeBlock(text: source)
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Palette.surface).frame(maxWidth: .infinity).frame(height: 180).accessibilityLabel("Drawing the diagram")
            }
        }
        .task(id: source) {
            let made = await Diagrams.shared.draw(source)
            guard !Task.isCancelled else { return }
            image = made; failed = made == nil
        }
    }
}

struct CodeBlock: View {
    let text: String
    var language: String?
    @Environment(\.codeSize) private var size
    @State private var colored: AttributedString?

    var body: some View {
        ScrollView(.horizontal) { Text(colored ?? AttributedString(text)).font(.system(size: 12 * size / CodeSize.normal, design: .monospaced)).lineSpacing(3).padding(14) }
            .scrollIndicators(.never).background(Palette.surface, in: .rect(cornerRadius: 10))
            .task(id: text) {
                guard let language = Language.of(fence: language) else { return }
                colored = await Task.detached { [text] in Syntax.colored(text, Syntax.paint(text, language)) }.value
            }
    }
}

/// The whole diagram on its own, to pinch, scroll or zoom with the buttons.
struct DiagramSheet: View {
    @Environment(\.dismiss) private var dismiss
    let image: NSImage
    @State private var canvas = ZoomScroll()
    /// Nearly the whole window, whatever its size when the sheet opens.
    @State private var size = NSApp.mainWindow.map { CGSize(width: max(700, $0.frame.width - 60), height: max(440, $0.frame.height - 70)) } ?? CGSize(width: 1060, height: 590)

    var body: some View {
        Canvas(canvas: canvas, image: image)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .bottom) {
                HStack(spacing: 2) {
                    tool("minus", "Zoom out", "-") { canvas.zoom(by: 1 / 1.4) }
                    tool("arrow.down.right.and.arrow.up.left", "Fit in the window", "0") { canvas.zoomed = false; canvas.fit() }
                    tool("plus", "Zoom in", "=") { canvas.zoom(by: 1.4) }
                }
                .padding(4).glassEffect(.regular.interactive(), in: .capsule).padding(16)
            }
            .overlay(alignment: .topTrailing) { Button("Done") { dismiss() }.buttonStyle(Solid(primary: true)).keyboardShortcut(.cancelAction).padding(16) }
            .presentationBackground(Palette.base)
    }

    private func tool(_ symbol: String, _ name: String, _ key: KeyEquivalent, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.mist).frame(width: 36, height: 28).contentShape(.capsule) }
            .buttonStyle(.plain).keyboardShortcut(key).help(name).accessibilityLabel(name)
    }

    private struct Canvas: NSViewRepresentable {
        let canvas: ZoomScroll, image: NSImage
        func makeNSView(context: Context) -> ZoomScroll { canvas.show(image); return canvas }
        func updateNSView(_ view: ZoomScroll, context: Context) {}
    }
}

/// Fits its picture to the space until you zoom.
final class ZoomScroll: NSScrollView {
    var zoomed = false

    func show(_ image: NSImage) {
        contentView = CenteringClip()
        drawsBackground = false; contentView.drawsBackground = false
        hasVerticalScroller = true; hasHorizontalScroller = true; scrollerStyle = .overlay
        allowsMagnification = true; minMagnification = 0.1; maxMagnification = 8
        documentView = Picture(image)
        NotificationCenter.default.addObserver(self, selector: #selector(pinched), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
    }
    @objc private func pinched() { zoomed = true }
    override func layout() { super.layout(); if !zoomed { fit() } }

    func fit() {
        guard let size = documentView?.frame.size, frame.width > 80, size.width > 0 else { return }
        let scale = min((frame.width - 64) / size.width, (frame.height - 120) / size.height, 1.6)
        if abs(scale - magnification) > 0.001 { magnification = scale }
    }
    func zoom(by factor: CGFloat) {
        zoomed = true
        let seen = documentVisibleRect
        setMagnification(min(max(magnification * factor, minMagnification), maxMagnification), centeredAt: NSPoint(x: seen.midX, y: seen.midY))
    }

    /// Redraws at every zoom level, so text stays sharp.
    private final class Picture: NSView {
        let image: NSImage
        init(_ image: NSImage) { self.image = image; super.init(frame: NSRect(origin: .zero, size: image.size)) }
        required init?(coder: NSCoder) { nil }
        override func draw(_ dirtyRect: NSRect) { image.representations.first?.draw(in: bounds) }
    }
    private final class CenteringClip: NSClipView {
        override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
            var bounds = super.constrainBoundsRect(proposed)
            guard let size = documentView?.frame.size else { return bounds }
            if bounds.width > size.width { bounds.origin.x = (size.width - bounds.width) / 2 }
            if bounds.height > size.height { bounds.origin.y = (size.height - bounds.height) / 2 }
            return bounds
        }
    }
}
