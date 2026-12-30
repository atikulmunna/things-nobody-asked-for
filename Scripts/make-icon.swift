// Draws Resources/AppIcon.icns from the same droid the app animates. Run ./Scripts/make-icon.sh.
import AppKit
import SwiftUI

@main
struct MakeIcon {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        let set = output.appendingPathComponent("AppIcon.iconset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                try png(points * scale).write(to: set.appendingPathComponent(name))
            }
        }
    }

    static func png(_ pixels: Int) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Draw on Apple's 1024 grid, y pointing down.
        let scale = CGFloat(pixels) / 1024
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: 0, y: -1024)
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath
        ctx.addPath(shape)
        ctx.clip()
        let colors = [DroidArt.color(0x2B302E), DroidArt.color(0x0F1211), DroidArt.color(0x000000)] as CFArray
        ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.5, 1])!,
                               start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        var pose = DroidPose()
        pose.eyes = .happy
        pose.lid = 0.34
        pose.arms = 0.75
        pose.glow = 1
        DroidArt.draw(pose, in: ctx, rect: CGRect(x: 200, y: 185, width: 624, height: 690))
        ctx.addPath(shape)
        // A thin rim, lit from above, like the dark icons Apple ships.
        ctx.setLineWidth(8)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let rim = [DroidArt.color(0xFFFFFF, 0.38), DroidArt.color(0xFFFFFF, 0.06), DroidArt.color(0xFFFFFF, 0.14)] as CFArray
        ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: rim, locations: [0, 0.55, 1])!,
                               start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
        return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    }
}
