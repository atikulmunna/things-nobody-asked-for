import SwiftUI
import Testing
@testable import Mergrove

struct BulletTests {
    @Test func wideTablesShareTheRoom() {
        #expect(TableLayout.widths([50, 60], in: 400) == [50, 60])
        #expect(TableLayout.widths([50, 600, 800], in: 450) == [50, 200, 200])
        // Too many columns stay readable and scroll instead.
        #expect(TableLayout.widths([300, 300, 300, 40], in: 200) == [130, 130, 130, 40])
    }
    @Test @MainActor func bulletsSayWhoseItIs() {
        let store = Store(environment: ["MERGROVE_DEMO": "1"])
        #expect(store.kind("robin-halvard/tidepool") == .yours)
        #expect(store.kind("northwind/tidepool") == .copy)
        #expect(store.kind("northwind/ledger") == .theirs)
        // Something from the inbox that is in neither list.
        #expect(store.kind("someone/else") == .theirs)
    }
    @Test @MainActor func bulletColorsSayWhatKind() {
        let store = Store(environment: ["MERGROVE_DEMO": "1"])
        let expected: [(String, Color)] = [("robin-halvard/tidepool", Palette.teal), ("robin-halvard/inkwell", Palette.amber), ("robin-halvard/stargazer", Palette.pink),
                                           ("northwind/atlas-api", Palette.blue), ("northwind/ledger", Palette.blue), ("northwind/tidepool", Palette.pink), ("someone/else", Palette.lichen)]
        for (id, color) in expected { #expect(Bullet.color(id, in: store) == color, "\(id)") }
    }
    @Test @MainActor func organizationsAreMarked() throws {
        let sample = Store(environment: ["MERGROVE_DEMO": "1"])
        #expect(sample.isOrganization("northwind") && !sample.isOrganization("lena-stormberg") && !sample.isOrganization("robin-halvard"))
        // A team with a normal account. The mark is still there the next time.
        let name = "OrganizationTests", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = Store(environment: ["MERGROVE_PINS": "a/b"], defaults: defaults)
        #expect(!store.isOrganization("team")); store.markOrganization("team"); #expect(store.isOrganization("team"))
        let next = Store(environment: ["MERGROVE_PINS": "a/b"], defaults: defaults)
        #expect(next.isOrganization("team")); next.markOrganization("team"); #expect(!next.isOrganization("team"))
        #expect(NSImage(systemSymbolName: "building.2.fill", accessibilityDescription: nil) != nil)
    }
}

@Suite struct TabIconTests {
    @Test func everySymbolExists() {
        for icon in [TabIcon.readme, .issues, .runs, .code, .releases, .people, .talk, .checks] {
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon)")
        }
    }
}
