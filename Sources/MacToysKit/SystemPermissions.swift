import AppKit
import ApplicationServices
import ScreenCaptureKit

/// The two privacy permissions several tools share, for macToys' General page.
public enum SystemPermissions {
    public static var accessibility: Bool { AXIsProcessTrusted() }
    public static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    public static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    public static func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() {
            // On recent macOS the call above may do nothing; asking ScreenCaptureKit brings up the prompt.
            Task { _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        }
        // Give the system prompt a moment before System Settings covers it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
