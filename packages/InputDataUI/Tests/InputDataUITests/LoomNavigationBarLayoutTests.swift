import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import TGUIKit
import XCTest
@testable import InputDataUI

final class LoomNavigationBarLayoutTests: XCTestCase {
    func testOpenBarsFollowOverrideEditsAndRemoval() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let previousCompiler = LoomCompilation.compile
        defer { LoomCompilation.compile = previousCompiler }
        LoomCompilation.compile = { source, prelude, libraries, trust in
            (try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust), [:])
        }
        let resolver = LoomScreenResolver(directory: directory, prelude: nil)
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.start { resolver.warm(id: $0) }
        let layout = LoomNavigationBarLayout(resolver: resolver)
        let defaults = NavigationBarButtonMetrics()
        var shared = defaults
        shared.leadingInset = 7
        shared.cornerRadius = 9
        var profile = shared
        profile.height = 36
        profile.topInset = 8
        profile.cornerRadius = nil
        var received: [NavigationBarButtonMetrics] = []
        let edited = expectation(description: "profile override")
        let reset = expectation(description: "profile reset")
        let profileSubscription = layout.metrics(for: "profileButtons").start(next: { metrics in
            received.append(metrics)
            if metrics == profile { edited.fulfill() }
            if received.count > 1 && metrics == defaults { reset.fulfill() }
        })
        defer { profileSubscription.dispose() }
        var regular: [NavigationBarButtonMetrics] = []
        let regularSubscription = layout.metrics(for: "buttons").start(next: { regular.append($0) })
        defer { regularSubscription.dispose() }
        XCTAssertEqual(received, [defaults])
        try resolver.writeOverride(id: LoomNavigationBarLayout.id, source: """
            meta buttons = ["leadingInset": 7, "cornerRadius": 9]
            meta profileButtons = ["height": 36, "topInset": 8, "trailingInset": -5, "cornerRadius": nil]
            Spacer()
            """)
        watcher.flush()
        wait(for: [edited], timeout: 5)
        XCTAssertEqual(regular, [defaults, shared])
        try resolver.removeOverride(id: LoomNavigationBarLayout.id)
        watcher.flush()
        wait(for: [reset], timeout: 5)
        XCTAssertEqual(received, [defaults, profile, defaults])
        XCTAssertEqual(regular, [defaults, shared, defaults])
    }
}
