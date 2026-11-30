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

    /// Call when the window moves or resizes. Returns false if it's now on another display, and the
    /// capture has to start over there.
    @discardableResult
    func follow(windowBounds: CGRect, scale: CGFloat, framesPerSecond: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let stream, let display else { return true }
        let center = CGPoint(x: windowBounds.midX, y: windowBounds.midY)
        guard display.frame.contains(center) else { return false }
        let visible = windowBounds.intersection(display.frame)
        // Still inside the captured area and not much smaller than it: nothing to do.
        let fits = requestedArea.contains(visible)
            && requestedArea.width - visible.width <= 3 * Self.margin
            && requestedArea.height - visible.height <= 3 * Self.margin
        guard !fits || scale != pixelScale || framesPerSecond != self.framesPerSecond else { return true }
        let now = CACurrentMediaTime()
        guard now - lastRequest > 0.04 else { return true }  // at most 25 times a second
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
        return true
    }

    /// Leaves out apps that opened since the capture started, if one of them has a window here.
    func excludeNewApps(onScreen windows: [WindowInfo]) {
        let area: CGRect
        lock.lock()
        guard !isRefreshing, stream != nil else { lock.unlock(); return }
        area = requestedArea
        let newcomers = windows.filter { $0.layer == 0 && !knownPIDs.contains($0.pid) && $0.bounds.intersects(area) }
        guard !newcomers.isEmpty else { lock.unlock(); return }
        isRefreshing = true
        // Don't ask again for these even if ScreenCaptureKit doesn't list them.
        knownPIDs.formUnion(newcomers.map(\.pid))
        lock.unlock()
        Task {
            defer { lock.withLock { isRefreshing = false } }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  let window = content.windows.first(where: { $0.windowID == windowID }) else { return }
            let (stream, display) = lock.withLock { (self.stream, self.display) }
            guard let stream, let display else { return }
            lock.withLock { knownPIDs.formUnion(content.applications.map(\.processID)) }
            try? await stream.updateContentFilter(Self.filter(content, window: window, display: display))
            Trace.log("left out \(newcomers.count) new window(s) from the capture of \(windowID)")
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
    /// Measures how round a window's top corners are. `rect` is the window, in pixels from the
    /// surface's top left; `background` is the colour around it. Walking in from the top-left corner
    /// along the diagonal, the first pixel that isn't background is where the corner's curve
    /// crosses the diagonal: r(1 − 1/√2) in from each edge, so r = (that distance) × (2 + √2).
    /// (macOS windows have the same radius at all four corners; the top is measured because title
    /// bars are rarely pure black, while window content often is.)
    func cornerRadius(in rect: CGRect, background: (red: UInt8, green: UInt8, blue: UInt8)) -> CGFloat? {
        guard pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        lock(options: .readOnly, seed: nil)
        defer { unlock(options: .readOnly, seed: nil) }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let rowBytes = bytesPerRow
        let left = max(Int(rect.minX.rounded()), 0)
        let top = max(Int(rect.minY.rounded()), 0)
        let limit = min(Int(rect.width / 2), Int(rect.height / 2), width - left, height - top, 160)
        guard limit > 4 else { return nil }
        for step in 0..<limit {
            let offset = (top + step) * rowBytes + (left + step) * 4
            let difference = max(abs(Int(bytes[offset + 2]) - Int(background.red)),
                                 abs(Int(bytes[offset + 1]) - Int(background.green)),
                                 abs(Int(bytes[offset]) - Int(background.blue)))
            if difference > 20 {
                return step == 0 ? 0 : (CGFloat(step) + 0.25) * (2 + 2.0.squareRoot())
            }
        }
        return nil
    }

    /// The colour of one pixel (x, y from the top left).
    func color(at x: Int, _ y: Int) -> (red: UInt8, green: UInt8, blue: UInt8)? {
        guard pixelFormat == kCVPixelFormatType_32BGRA, x >= 0, y >= 0, x < width, y < height else { return nil }
        lock(options: .readOnly, seed: nil)
        defer { unlock(options: .readOnly, seed: nil) }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let offset = y * bytesPerRow + x * 4
        return (bytes[offset + 2], bytes[offset + 1], bytes[offset])
    }
}
