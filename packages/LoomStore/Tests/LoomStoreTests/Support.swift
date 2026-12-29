import Foundation
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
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

func makeRuntime(_ source: String, session: LoomStoreSession? = nil, activate: Bool = false) throws -> LoomRustSession {
    let libraries = session.map { LoomTelegramLibraries.registry().merged(with: LoomStoreLibrary.make($0)) } ?? LoomTelegramLibraries.registry()
    let runtime = LoomRustSession(document: try LoomCompiler.compile(source, libraries: libraries, trust: .untrusted), libraries: libraries, trust: .untrusted)
    if activate { runtime.activateSources() }
    return runtime
}

final class FakeClock { var now: TimeInterval = 1000 }

final class DeferredStoreBackend: LoomStoreBackend {
    private var reply: (([Data: Data]) -> Void)?
    private(set) var loads = 0
    private let holdRegistry: Bool

    init(holdRegistry: Bool = false) { self.holdRegistry = holdRegistry }
    func loadRegistry(_ done: @escaping (Data?) -> Void) { if !holdRegistry { done(nil) } }
    func load(_ ids: [Data], _ done: @escaping ([Data: Data]) -> Void) { loads += 1; reply = done }
    func finish() { let cb = reply; reply = nil; cb?([:]) }
    func commit(_ blobs: [Data: Data?], registry: Data, _ done: @escaping () -> Void) { done() }
}
