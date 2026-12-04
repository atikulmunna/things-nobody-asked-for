import Foundation

/// `GLASSNOTCH_TRACE=1`: timestamped debug lines on standard error.
let notchTracing = ProcessInfo.processInfo.environment["GLASSNOTCH_TRACE"] != nil

func notchTrace(_ message: @autoclosure () -> String) {
    guard notchTracing else { return }
    let time = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second().secondFraction(.fractional(2)))
    FileHandle.standardError.write(Data("GlassNotch \(time) \(message())\n".utf8))
}
