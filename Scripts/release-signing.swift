// Signs the checksums of a release, so that JunkDroid only installs updates you published.
//
//     swift Scripts/release-signing.swift keygen        makes the key (once) and prints its public half
//     swift Scripts/release-signing.swift sign FILE     writes FILE.sig (Ed25519, base64)
//     swift Scripts/release-signing.swift public        prints the public half again
//
// The key is outside the repository, in ~/.junkdroid/update-signing.key (or the file named by JUNKDROID_UPDATE_KEY). Keep a
// backup: without it, installed copies take no more updates. Its public half is UpdateKey in Resources/Info.plist.

import CryptoKit
import Foundation

let place = ProcessInfo.processInfo.environment["JUNKDROID_UPDATE_KEY"] ?? NSHomeDirectory() + "/.junkdroid/update-signing.key"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
func key() -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: place, encoding: .utf8), let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("No signing key at \(place). Make one with: swift Scripts/release-signing.swift keygen") }
    return key
}

let words = CommandLine.arguments.dropFirst()
switch words.first {
case "keygen":
    guard !FileManager.default.fileExists(atPath: place) else { fail("\(place) is there already and stays as it is.") }
    let new = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(atPath: (place as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard FileManager.default.createFile(atPath: place, contents: new.rawRepresentation.base64EncodedData(), attributes: [.posixPermissions: 0o600]) else { fail("Couldn't write \(place)") }
    print(new.publicKey.rawRepresentation.base64EncodedString())
case "public": print(key().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let file = words.dropFirst().first, let data = FileManager.default.contents(atPath: file) else { fail("Usage: sign FILE") }
    try key().signature(for: data).base64EncodedString().write(toFile: file + ".sig", atomically: true, encoding: .utf8)
default: fail("Usage: swift Scripts/release-signing.swift keygen | public | sign FILE")
}
