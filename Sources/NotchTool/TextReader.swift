import AppKit
import Vision

/// Reads the text in a picture, on this Mac.
///
/// The first time after a macOS update, macOS takes about 25 seconds to prepare its recognition
/// model for an app (it's kept per macOS build). Capture Text then looked broken, so the model is
/// prepared ahead of time.
enum TextReader {
    enum Result: Equatable {
        case text(String)
        case nothing
        case failed
    }

    private static let preparedKey = "textModelPreparedForBuild"
    private static let build = ProcessInfo.processInfo.operatingSystemVersionString

    /// Gets the model ready in the background, once per macOS build.
    @MainActor
    static func prepare(after delay: TimeInterval = 20) {
        let defaults = ToolStore.defaults
        guard defaults.string(forKey: preparedKey) != build else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            guard let picture = samplePicture() else { return }
            let start = Date()
            let result = read(VNImageRequestHandler(cgImage: picture))
            notchTrace("text: model prepared in \(String(format: "%.1f", Date().timeIntervalSince(start))) s (\(result))")
            if result != .failed { DispatchQueue.main.async { markPrepared() } }
        }
    }

    @MainActor
    static func markPrepared() {
        ToolStore.defaults.set(build, forKey: preparedKey)
    }

    static func read(at url: URL) -> Result {
        read(VNImageRequestHandler(url: url))
    }

    private static func read(_ handler: VNImageRequestHandler) -> Result {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do {
            try handler.perform([request])
        } catch {
            notchTrace("text: recognition failed: \(error)")
            return .failed
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? .nothing : .text(lines.joined(separator: "\n"))
    }

    /// A few words to recognize: an empty picture wouldn't load the part that reads letters.
    private static func samplePicture() -> CGImage? {
        guard let context = CGContext(data: nil, width: 360, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 360, height: 80))
        context.textPosition = CGPoint(x: 20, y: 28)
        let text = NSAttributedString(string: "Reading text", attributes: [.font: NSFont.systemFont(ofSize: 32)])
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()
    }
}
