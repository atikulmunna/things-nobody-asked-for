import CoreAudio

/// Whether an app is sending sound to the output right now, from Core Audio's per-process state
/// (the same source call detection uses for the microphone). A muted browser tab keeps telling
/// Now Playing that it plays, but stops producing audio, which is how "playing, muted" is told
/// apart from playing with sound.
enum AudioOutputProbe {
    /// Players whose audio processes are matched reliably (their own process or helpers sharing
    /// the bundle ID prefix, or WebKit's GPU process for Safari). Other apps are only judged
    /// silent after they have been heard once, in case their sound comes from elsewhere.
    static func isWellKnown(_ appBundleID: String) -> Bool {
        let prefixes = ["org.mozilla.", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
                        "company.thebrowser.", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
                        "com.apple.Safari", "com.spotify.client", "com.apple.Music", "com.apple.TV",
                        "com.apple.podcasts", "org.videolan.vlc", "com.colliderli.iina"]
        return prefixes.contains { appBundleID.hasPrefix($0) }
    }

    /// True if any audio process of the app is running output, false if it has some but none is,
    /// nil if Core Audio knows no process of it.
    @MainActor
    static func isOutputting(appBundleID: String) -> Bool? {
        let families = audioBundleIDs(for: appBundleID)
        var found = false
        let objects = processObjects()
        // A process's bundle ID never changes: ask Core Audio once per process, not every second.
        bundleIDs = bundleIDs.filter { objects.contains($0.key) }
        for object in objects {
            let bundle: String?
            if let known = bundleIDs[object] {
                bundle = known
            } else {
                bundle = string(object, kAudioProcessPropertyBundleID)
                bundleIDs[object] = .some(bundle)
            }
            guard let bundle,
                  families.contains(where: { bundle == $0 || bundle.hasPrefix($0 + ".") }) else { continue }
            found = true
            if uint32(object, kAudioProcessPropertyIsRunningOutput) == 1 { return true }
        }
        return found ? false : nil
    }

    @MainActor private static var bundleIDs: [AudioObjectID: String?] = [:]

    /// The Core Audio processes that play an app's sound: the player's own process and the app's
    /// helpers. WebKit's process plays for other apps too, so it only counts when it's the player.
    @MainActor
    static func processes(pid: Int, appBundleID: String) -> [AudioObjectID] {
        let families = audioBundleIDs(for: appBundleID).filter { !$0.hasPrefix("com.apple.WebKit") }
        return processObjects().filter { object in
            if Int(Int32(bitPattern: uint32(object, kAudioProcessPropertyPID))) == pid { return true }
            guard let bundle = string(object, kAudioProcessPropertyBundleID) else { return false }
            return families.contains { bundle == $0 || bundle.hasPrefix($0 + ".") }
        }
    }

    /// The default output device is muted.
    static func isSystemOutputMuted() -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioObjectPropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr && muted != 0
    }

    /// Bundle IDs whose processes play the app's sound. Chromium helpers keep the browser's prefix
    /// ("com.google.Chrome.helper"), but a channel build's helper drops the channel
    /// ("com.google.Chrome.beta" plays through "com.google.Chrome.helper").
    private static func audioBundleIDs(for app: String) -> [String] {
        var ids = [app]
        let parts = app.split(separator: ".")
        if parts.count >= 3 { ids.append(parts.dropLast().joined(separator: ".") + ".helper") }
        if app.hasPrefix("com.apple.Safari") { ids.append("com.apple.WebKit.GPU") }
        return ids
    }

    // MARK: - Core Audio

    private static func processObjects() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return nil }
        return device
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              let string = value?.takeRetainedValue() as String?, !string.isEmpty else { return nil }
        return string
    }
}
