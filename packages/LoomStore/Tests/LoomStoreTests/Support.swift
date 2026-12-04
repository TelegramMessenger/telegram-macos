import Foundation
import XCTest
import LoomCore
@testable import LoomStore

func spin(_ seconds: TimeInterval = 0.05, until: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if until() { return }
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
}

func loaded(_ store: LoomStore, _ namespaces: LoomStoreNamespace...) {
    for ns in namespaces {
        var done = false
        store.prepare(ns) { done = true }
        spin(2) { done }
        XCTAssertTrue(done, "namespace \(ns) loads")
    }
}

func scratchDirectory(_ name: String) -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("LoomStoreTests-\(name)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

final class FakeClock {
    var now: TimeInterval = 1000
}
