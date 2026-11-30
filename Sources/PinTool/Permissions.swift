import AppKit
import ApplicationServices
import ScreenCaptureKit

/// GlassPin needs two privacy permissions, both granted in System Settings › Privacy & Security.
enum Permissions {
    /// To find the window you're using, follow it, and bring it forward when you click it.
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// To show a live view of the pinned window above other apps' windows.
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Adds GlassPin to the Accessibility list and, the first time, shows the system prompt.
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Adds GlassPin to the Screen & System Audio Recording list and shows the system prompt.
    static func requestScreenRecording() {
        guard !CGRequestScreenCaptureAccess() else { return }
        // On recent macOS the call above may do nothing at all; asking ScreenCaptureKit for the list
        // of windows is what brings up the prompt.
        Task { _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
