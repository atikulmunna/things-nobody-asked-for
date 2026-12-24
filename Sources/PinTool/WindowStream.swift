import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// A live capture of one window with ScreenCaptureKit.
///
/// It captures the part of the display around the window with every app left out except that one
/// window, rather than capturing the window itself: on macOS 26 a window captured on its own (or
/// through an app or "including" filter) gets a recording badge in place of its traffic lights.
/// Left on its own like this, the window is drawn whole even where other windows cover it.
///
/// The captured area is the window plus a margin, so the window can move a little before the
/// capture has to follow, and frames arrive only when the window's content changes.
final class WindowStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Frame: @unchecked Sendable {
        let surface: IOSurface
        /// The part of the screen this frame shows, in global coordinates (y down).
        let area: CGRect
    }

    /// How far beyond the window the capture reaches, in points.
    static let margin: CGFloat = 80

    private let windowID: CGWindowID
    private let queue = DispatchQueue(label: "io.github.atikulmunna.glasspin.capture", qos: .userInteractive)
    private let onFrame: @Sendable (Frame) -> Void
    private let onStop: @Sendable (Error) -> Void

    private let lock = NSLock()
    // Guarded by `lock`.
    private var stream: SCStream?
    private var display: SCDisplay?
    private var appliedArea: CGRect = .null
    private var requestedArea: CGRect = .null
    private var pixelScale: CGFloat = 2
    private var framesPerSecond = 60
    private var lastRequest: CFTimeInterval = 0
    private var knownPIDs: Set<pid_t> = []
    private var isRefreshing = false
    private var lastRefresh: CFTimeInterval = 0

    init(windowID: CGWindowID, onFrame: @escaping @Sendable (Frame) -> Void, onStop: @escaping @Sendable (Error) -> Void) {
        self.windowID = windowID
        self.onFrame = onFrame
        self.onStop = onStop
    }

    /// The display the capture is on, in global coordinates.
    var displayFrame: CGRect? {
        lock.withLock { display?.frame }
    }

    func start(windowBounds: CGRect, scale: CGFloat, framesPerSecond: Int) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw NSError(domain: "GlassPin", code: 1, userInfo: [NSLocalizedDescriptionKey: "Window \(windowID) isn't capturable"])
        }
        guard let display = Self.display(for: windowBounds, in: content.displays) else {
            throw NSError(domain: "GlassPin", code: 2, userInfo: [NSLocalizedDescriptionKey: "No display shows window \(windowID)"])
        }
        let area = Self.area(around: windowBounds, on: display)
        let filter = Self.filter(content, window: window, display: display)
        let stream = SCStream(filter: filter, configuration: Self.configuration(area, display, scale, framesPerSecond), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        lock.withLock {
            self.stream = stream
            self.display = display
            appliedArea = area
            requestedArea = area
            pixelScale = scale
            self.framesPerSecond = framesPerSecond
            knownPIDs = Set(content.applications.map(\.processID))
        }
        try await stream.startCapture()
        Trace.log("capturing window \(windowID) in \(area) on display \(display.displayID)")
    }

    enum Follow { case following, otherDisplay }

    /// Call every frame with where the window is. Returns .otherDisplay if its middle is now on
    /// another display (one of `displays`, global coordinates), and the capture has to start over
    /// there. A window whose middle is on no display at all is sliding with a Space switch (or
    /// dragged mostly off screen): the capture is left as it is.
    @discardableResult
    func follow(windowBounds: CGRect, displays: [CGRect], scale: CGFloat, framesPerSecond: Int) -> Follow {
        lock.lock()
        defer { lock.unlock() }
        guard let stream, let display else { return .following }
        let center = CGPoint(x: windowBounds.midX, y: windowBounds.midY)
        if !display.frame.contains(center) {
            return displays.contains { $0.contains(center) && $0 != display.frame } ? .otherDisplay : .following
        }
        let visible = windowBounds.intersection(display.frame)
        guard !visible.isNull, visible.width > 1, visible.height > 1 else { return .following }
        // Still inside the captured area and not much smaller than it: nothing to do.
        let fits = requestedArea.contains(visible)
            && requestedArea.width - visible.width <= 3 * Self.margin
            && requestedArea.height - visible.height <= 3 * Self.margin
        guard !fits || scale != pixelScale || framesPerSecond != self.framesPerSecond else { return .following }
        let now = CACurrentMediaTime()
        guard now - lastRequest > 0.04 else { return .following }  // at most 25 times a second
        lastRequest = now
        let area = Self.area(around: windowBounds, on: display)
        requestedArea = area
        pixelScale = scale
        self.framesPerSecond = framesPerSecond
        stream.updateConfiguration(Self.configuration(area, display, scale, framesPerSecond)) { [weak self] error in
            guard let self else { return }
            if let error {
                Trace.log("move capture: \(error.localizedDescription)")
            } else {
                self.lock.withLock { if self.requestedArea == area { self.appliedArea = area } }
            }
        }
        return .following
    }

    /// Leaves out apps whose windows ScreenCaptureKit didn't list when the capture started (apps
    /// launched since, or that had no windows then), once one of their windows shows up here.
    /// An app only counts as handled once the refreshed list really includes it; until then this
    /// tries again every half second, or its window would show inside the live view for good.
    func excludeNewApps(onScreen windows: [WindowInfo]) {
        let area: CGRect
        lock.lock()
        let now = CACurrentMediaTime()
        guard !isRefreshing, stream != nil, now - lastRefresh > 0.5 else { lock.unlock(); return }
        area = requestedArea
        let newcomers = windows.filter { $0.layer == 0 && !knownPIDs.contains($0.pid) && $0.bounds.intersects(area) }
        guard !newcomers.isEmpty else { lock.unlock(); return }
        isRefreshing = true
        lastRefresh = now
        lock.unlock()
        let pids = Set(newcomers.map(\.pid))
        Task {
            defer { lock.withLock { isRefreshing = false } }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  let window = content.windows.first(where: { $0.windowID == windowID }) else { return }
            let (stream, display) = lock.withLock { (self.stream, self.display) }
            guard let stream, let display else { return }
            let listed = Set(content.applications.map(\.processID))
            do {
                try await stream.updateContentFilter(Self.filter(content, window: window, display: display))
                lock.withLock { knownPIDs.formUnion(listed) }
            } catch {
                Trace.log("couldn't update the capture of \(windowID): \(error.localizedDescription)")
                return
            }
            let names = pids.map { NSRunningApplication(processIdentifier: $0)?.localizedName ?? "pid \($0)" }.sorted()
            let missing = pids.subtracting(listed)
            Trace.log("left out \(names.joined(separator: ", ")) from the capture of \(windowID)" + (missing.isEmpty ? "" : "; not listed yet, will retry"))
        }
    }

    func stop() {
        let stream = lock.withLock {
            let stream = self.stream
            self.stream = nil
            return stream
        }
        stream?.stopCapture(completionHandler: nil)
    }

    // MARK: Setup

    private static func filter(_ content: SCShareableContent, window: SCWindow, display: SCDisplay) -> SCContentFilter {
        // Every app is left out (GlassPin's own panels included), except this one window.
        SCContentFilter(display: display, excludingApplications: content.applications, exceptingWindows: [window])
    }

    private static func display(for bounds: CGRect, in displays: [SCDisplay]) -> SCDisplay? {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        return displays.first { $0.frame.contains(center) }
            ?? displays.max { $0.frame.intersection(bounds).width * $0.frame.intersection(bounds).height
                < $1.frame.intersection(bounds).width * $1.frame.intersection(bounds).height }
    }

    /// The window plus the margin, kept on the display, in whole points.
    private static func area(around bounds: CGRect, on display: SCDisplay) -> CGRect {
        bounds.insetBy(dx: -margin, dy: -margin).intersection(display.frame).integral
    }

    private static func configuration(_ area: CGRect, _ display: SCDisplay, _ scale: CGFloat, _ framesPerSecond: Int) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        configuration.width = max(Int((area.width * scale).rounded()), 1)
        configuration.height = max(Int((area.height * scale).rounded()), 1)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        // Display captures fill everything that isn't the window with an opaque colour (they ignore
        // a clear one), so the live view is masked to the window's corners. Without the window's
        // shadow, the corners stay that plain colour, which is how their radius is measured.
        configuration.backgroundColor = .black
        configuration.ignoreShadowsDisplay = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(framesPerSecond, 30)))
        configuration.queueDepth = 4
        configuration.showsCursor = false
        return configuration
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let statusValue = attachments[.status] as? Int,
              SCFrameStatus(rawValue: statusValue) == .complete,
              let pixelBuffer = sampleBuffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return }
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let area: CGRect = lock.withLock {
            // A frame the size of the requested area is from the new configuration, even if its
            // completion handler hasn't run yet.
            if requestedArea != appliedArea,
               abs(requestedArea.width * pixelScale - width) < 1.5, abs(requestedArea.height * pixelScale - height) < 1.5,
               abs(appliedArea.width * pixelScale - width) >= 1.5 || abs(appliedArea.height * pixelScale - height) >= 1.5 {
                appliedArea = requestedArea
            }
            return appliedArea
        }
        onFrame(Frame(surface: surface, area: area))
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Trace.log("capture of \(windowID) stopped: \(error.localizedDescription)")
        lock.withLock { self.stream = nil }
        onStop(error)
    }
}

extension IOSurface {
    /// Where a window's drawn pixels are, in pixels, measured in a display capture in which
    /// everything but the window is pure black.
    struct VisibleShape {
        /// How far the drawn window sits inside each edge of its frame: some apps' frames are a
        /// little larger than what they draw.
        var left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat
        var radius: CGFloat?
    }

    /// `rect` is the window's frame, in pixels from the surface's top left. Any light at all counts
    /// as window (the background is exactly black), so dark windows measure as well as light ones.
    /// The corner radius comes from walking in from a corner along the diagonal: the first lit pixel
    /// is where the curve crosses it, r(1 − 1/√2) in from each edge, so r = distance × (2 + √2). Dark
    /// content can only make an edge or corner look further in, so the smallest reading is used. A
    /// side with no black margin outside it (it touches the edge of the display) isn't measured.
    func visibleShape(in rect: CGRect) -> VisibleShape? {
        guard pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        lock(options: .readOnly, seed: nil)
        defer { unlock(options: .readOnly, seed: nil) }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let rowBytes = bytesPerRow, w = width, h = height
        let left = Int(rect.minX.rounded()), top = Int(rect.minY.rounded())
        let right = Int(rect.maxX.rounded()) - 1, bottom = Int(rect.maxY.rounded()) - 1
        guard right - left > 40, bottom - top > 40 else { return nil }

        func lit(_ x: Int, _ y: Int) -> Bool? {
            guard x >= 0, y >= 0, x < w, y < h else { return nil }
            let offset = y * rowBytes + x * 4
            return max(bytes[offset], bytes[offset + 1], bytes[offset + 2]) > 6
        }
        let limit = min((right - left) / 4, (bottom - top) / 4, 80)
        func scan(from start: (Int, Int), step: (Int, Int)) -> Int? {
            for i in 0..<limit {
                guard let on = lit(start.0 + step.0 * i, start.1 + step.1 * i) else { return nil }
                if on { return i }
            }
            return nil
        }
        let open = (left: left >= 2, top: top >= 2, right: right <= w - 3, bottom: bottom <= h - 3)
        let xs = [0.3, 0.5, 0.7].map { left + Int(Double(right - left) * $0) }
        let ys = [0.3, 0.5, 0.7].map { top + Int(Double(bottom - top) * $0) }
        func inset(_ starts: [(Int, Int)], _ step: (Int, Int)) -> Int {
            starts.compactMap { scan(from: $0, step: step) }.min() ?? 0
        }
        let l = open.left ? inset(ys.map { (left, $0) }, (1, 0)) : 0
        let r = open.right ? inset(ys.map { (right, $0) }, (-1, 0)) : 0
        let t = open.top ? inset(xs.map { ($0, top) }, (0, 1)) : 0
        let b = open.bottom ? inset(xs.map { ($0, bottom) }, (0, -1)) : 0
        let corners: [((Int, Int), (Int, Int), Bool)] = [
            ((left + l, top + t), (1, 1), open.left && open.top),
            ((right - r, top + t), (-1, 1), open.right && open.top),
            ((left + l, bottom - b), (1, -1), open.left && open.bottom),
            ((right - r, bottom - b), (-1, -1), open.right && open.bottom),
        ]
        let radii = corners.compactMap { start, step, measurable -> CGFloat? in
            guard measurable, let distance = scan(from: start, step: step) else { return nil }
            return (CGFloat(distance) + 0.25) * (2 + 2.0.squareRoot())
        }
        return VisibleShape(left: CGFloat(l), top: CGFloat(t), right: CGFloat(r), bottom: CGFloat(b), radius: radii.min())
    }
}

extension CGImage {
    /// The window's drawn shape in its own picture: transparent outside its rounded corners and any
    /// margin, opaque inside, whatever colour it draws (unlike the display capture, where a window
    /// that's black up to its edge can't be told from the background). In pixels, like VisibleShape.
    func opaqueShape() -> IOSurface.VisibleShape? {
        guard width > 40, height > 40,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let alpha = data.assumingMemoryBound(to: UInt8.self), w = width, h = height
        // The context's rows run top to bottom in memory, like the picture.
        func solid(_ x: Int, _ y: Int) -> Bool? { x >= 0 && y >= 0 && x < w && y < h ? alpha[y * w + x] > 127 : nil }
        let limit = min(w / 4, h / 4, 80)
        func scan(_ start: (Int, Int), _ step: (Int, Int)) -> Int? {
            for i in 0..<limit { guard let on = solid(start.0 + step.0 * i, start.1 + step.1 * i) else { return nil }; if on { return i } }
            return nil
        }
        let xs = [0.3, 0.5, 0.7].map { Int(Double(w) * $0) }, ys = [0.3, 0.5, 0.7].map { Int(Double(h) * $0) }
        func inset(_ starts: [(Int, Int)], _ step: (Int, Int)) -> Int { starts.compactMap { scan($0, step) }.min() ?? 0 }
        let l = inset(ys.map { (0, $0) }, (1, 0)), r = inset(ys.map { (w - 1, $0) }, (-1, 0))
        let t = inset(xs.map { ($0, 0) }, (0, 1)), b = inset(xs.map { ($0, h - 1) }, (0, -1))
        let corners: [((Int, Int), (Int, Int))] = [((l, t), (1, 1)), ((w - 1 - r, t), (-1, 1)), ((l, h - 1 - b), (1, -1)), ((w - 1 - r, h - 1 - b), (-1, -1))]
        let radii = corners.compactMap { start, step in scan(start, step).map { (CGFloat($0) + 0.25) * (2 + 2.0.squareRoot()) } }
        return IOSurface.VisibleShape(left: CGFloat(l), top: CGFloat(t), right: CGFloat(r), bottom: CGFloat(b), radius: radii.min())
    }
}
