import XCTest
@testable import LockdownMode
@testable import LocalAgent

final class ProviderLinkTests: XCTestCase {
    func testOffOpensProviderLinkDirectlyDespiteStoredNever() {
        withDefaults {
            LockdownMode.setRule(.never, for: .links)
            LockdownMode.isEnabled = false
            openProviderLink("https://provider.example/off")
            XCTAssertEqual(NSWorkspace.shared.opened.map(\.absoluteString), ["https://provider.example/off"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            XCTAssertEqual(NavigationPrompts.blocked, 0)
        }
    }

    func testDefaultOpensProviderLinkDirectly() {
        withDefaults {
            LockdownMode.isEnabled = true
            XCTAssertEqual(LockdownMode.rule(for: .links), .ask)
            openProviderLink("https://provider.example/default")
            XCTAssertEqual(NSWorkspace.shared.opened.map(\.absoluteString), ["https://provider.example/default"])
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            XCTAssertEqual(NavigationPrompts.blocked, 0)
        }
    }

    func testStricterNeverBlocksProviderLinkWithoutConfirmation() {
        withDefaults {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.never, for: .links)
            openProviderLink("https://provider.example/never")
            XCTAssertTrue(NSWorkspace.shared.opened.isEmpty)
            XCTAssertEqual(NavigationPrompts.confirmations, 0)
            XCTAssertEqual(NavigationPrompts.blocked, 1)
        }
    }

    private func withDefaults(_ test: () -> Void) {
        let suite = "ProviderLinkTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        NavigationPrompts.confirmations = 0
        NavigationPrompts.blocked = 0
        NSWorkspace.shared.opened = []
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        test()
    }
}
