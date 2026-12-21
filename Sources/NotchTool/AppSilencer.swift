import AppKit
import CoreAudio

/// Cuts one app's sound, for players macOS doesn't let macToys pause (see MediaRemotePlayers.m).
///
/// A Core Audio process tap set to `muted` keeps the app's audio from reaching the speakers. The
/// audio is never read. Taps belong to this process, so quitting macToys gives every app its sound back.
@MainActor
final class AppSilencer: ObservableObject {
    /// Silenced players, by process.
    @Published private(set) var silenced: Set<Int> = []
    private var taps: [Int: AudioObjectID] = [:]
    private var starting: Set<Int> = []

    /// False when the app has no audio Core Audio can find, or macOS refused.
    func silence(pid: Int, appID: String) async -> Bool {
        guard taps[pid] == nil, !starting.contains(pid) else { return true }
        let processes = AudioOutputProbe.processes(pid: pid, appBundleID: appID)
        guard !processes.isEmpty else {
            notchTrace("silence: \(appID) has no audio process")
            return false
        }
        starting.insert(pid)
        // Off the main thread: macOS may ask for permission before answering.
        let (status, tap) = await Task.detached(priority: .userInitiated) { () -> (OSStatus, AudioObjectID) in
            let description = CATapDescription(stereoMixdownOfProcesses: processes)
            description.name = "macToys: silenced app"
            description.isPrivate = true
            description.muteBehavior = .muted
            var tap = AudioObjectID(kAudioObjectUnknown)
            return (AudioHardwareCreateProcessTap(description, &tap), tap)
        }.value
        starting.remove(pid)
        notchTrace("silence: \(appID) (\(processes.count) audio process(es)): status \(status), tap \(tap)")
        guard status == noErr, tap != kAudioObjectUnknown else { return false }
        taps[pid] = tap
        silenced.insert(pid)
        return true
    }

    func restore(pid: Int) {
        guard let tap = taps.removeValue(forKey: pid) else { return }
        silenced.remove(pid)
        let status = AudioHardwareDestroyProcessTap(tap)
        notchTrace("silence: sound restored for \(pid), status \(status)")
    }

    func restoreAll() {
        taps.keys.forEach(restore)
    }
}
