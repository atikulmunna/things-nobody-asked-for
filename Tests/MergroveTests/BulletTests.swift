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
}

@Suite struct TabIconTests {
    @Test func everySymbolExists() {
        for icon in [TabIcon.readme, .issues, .runs, .code, .talk, .checks] {
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon)")
        }
    }
}
