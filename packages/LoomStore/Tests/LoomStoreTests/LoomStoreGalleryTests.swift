import Foundation
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomTools
@testable import LoomStore
import LoomGalleryDemos

final class LoomStoreGalleryTests: XCTestCase {
    func testStorageDemoKeepsItsValuesAcrossReopening() throws {
        guard let page = LoomGallery.page("storage") else { return XCTFail("the storage page is in the gallery") }
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let namespace = LoomStoreNamespace.document(id: "gallery", publisher: .content(hash: "demo", scope: "test"))
        loaded(store, namespace)
        func open() throws -> LoomRuntime {
            let libraries = LoomTelegramLibraries.registry().merged(with: LoomStoreLibrary.make(store.session(namespace)))
            let doc = try LoomCompiler.compile(page.source, libraries: libraries, trust: .app)
            let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }
        let first = try open()
        first.set("draft", .string("milk"))
        XCTAssertTrue(first.handle("add"))
        first.set("draft", .string("eggs"))
        XCTAssertTrue(first.handle("add"))
        spin(1) { _ = first.flush(); return store.get(namespace, "notes").map { if case let .list(l) = $0 { return l.count == 2 } else { return false } } ?? false }
        store.apply(namespace, [.set("count", .int(3))])
        let second = try open()
        XCTAssertEqual(second.value(of: "counter"), .int(3))
        guard case let .list(notes)? = second.value(of: "notes") else { return XCTFail() }
        let texts: [Value] = notes.compactMap { if case let .record(r) = $0 { return r["text"] } else { return nil } }
        let ids: [Value] = notes.compactMap { if case let .record(r) = $0 { return r["id"] } else { return nil } }
        XCTAssertEqual(texts, [.string("milk"), .string("eggs")])
        XCTAssertEqual(ids, [.int(1), .int(2)])
    }
}
