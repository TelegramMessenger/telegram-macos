import Foundation
import LoomAssetClient
import LoomAssetCore
import LoomAssetWire
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPluginsCore
import LoomPluginsTestSupport

final class PluginMetadataServiceTests: XCTestCase {
    private final class Counter {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
        func increment() { lock.lock(); value += 1; lock.unlock() }
    }

    private var requests = Counter()

    override func setUp() {
        super.setUp()
        requests = Counter()
        let requests = self.requests
        LoomPluginMetadata.installService { data in
            XCTAssertFalse(Thread.isMainThread)
            requests.increment()
            return try LoomAssetJSONParser.parse(data, limits: .pluginMetadata, requiresRecord: false, uniqueKeys: true)
        }
    }

    override func tearDown() {
        LoomPluginMetadata.installService(nil)
        super.tearDown()
    }

    private func manifest(id: String = "org.example.metadata") throws -> [String: Data] {
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Example", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "store", "required": false, "reason": "plugin.reason"]],
            "extensions": [["id": "settings", "point": "settings", "document": "main", "title": "Example"]]
        ]
        return [
            "plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
            "l10n/en.json": Data(#"{"plugin.reason":"Keeps notes"}"#.utf8),
            "documents/main.loom": Data("state context = [:]\nText(\"x\")".utf8)
        ]
    }

    private func prepare(_ inputs: [Data]) -> Error? {
        let done = expectation(description: "prepared")
        var failure: Error?
        LoomPluginMetadata.prepare(inputs) { error in
            XCTAssertTrue(Thread.isMainThread)
            failure = error
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return failure
    }

    func testMainThreadNeverParsesAndUsesPreparedValues() throws {
        let bytes = Data(#"{"a":"1","b":"2"}"#.utf8)
        XCTAssertThrowsError(try LoomPluginMetadata.decode([String: String].self, from: bytes)) { error in
            XCTAssertEqual((error as? LoomPluginMetadataPending)?.inputs, [bytes])
        }
        XCTAssertEqual(requests.count, 0)
        XCTAssertNil(prepare([bytes, bytes]))
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(try LoomPluginMetadata.decode([String: String].self, from: bytes), ["a": "1", "b": "2"])
        XCTAssertNil(prepare([bytes]))
        XCTAssertEqual(requests.count, 1)
    }

    func testDeveloperManifestRequiresPreparationAndCachesMalformedInput() throws {
        let manifest = Data(#"{"name":"Example"}"#.utf8)
        let duplicate = Data(#"{"name":"First","name":"Second"}"#.utf8)
        XCTAssertThrowsError(try LoomPluginMetadata.developerObject(manifest)) { XCTAssertTrue($0 is LoomPluginMetadataPending) }
        XCTAssertEqual(requests.count, 0)
        XCTAssertNil(prepare([manifest, duplicate]))
        XCTAssertEqual(try LoomPluginMetadata.developerObject(manifest)["name"] as? String, "Example")
        XCTAssertThrowsError(try LoomPluginMetadata.developerObject(duplicate))
        XCTAssertThrowsError(try LoomPluginMetadata.developerObject(Data(repeating: 0, count: LoomPluginPackage.maxSource + 1)))
        XCTAssertEqual(requests.count, 2)
        LoomPluginMetadata.installService(nil)
        XCTAssertThrowsError(try LoomPluginMetadata.developerObject(manifest))
    }

    func testMalformedPreparedInputFailsInsteadOfStayingPending() throws {
        let duplicate = Data(#"{"a":"1","a":"2"}"#.utf8)
        XCTAssertNil(prepare([duplicate]))
        XCTAssertNoThrow(try LoomPluginMetadata.require([duplicate]))
        XCTAssertThrowsError(try LoomPluginMetadata.decode([String: String].self, from: duplicate)) { error in
            XCTAssertNil(error as? LoomPluginMetadataPending)
        }
    }

    private func offMain<T>(_ work: @escaping () -> T) -> T {
        let group = DispatchGroup()
        var result: T?
        group.enter()
        DispatchQueue.global().async {
            result = work()
            group.leave()
        }
        group.wait()
        return result!
    }

    func testBackgroundDecodeUsesServiceAndTransientFailuresStayTransient() throws {
        let bytes = Data(#"["x"]"#.utf8)
        let decoded = offMain { try? LoomPluginMetadata.decode([String].self, from: bytes) }
        XCTAssertEqual(decoded, ["x"])
        XCTAssertEqual(requests.count, 1)
        LoomPluginMetadata.installService { _ in throw LoomAssetClient.Failure.busy }
        let failure = offMain { () -> Error? in
            do { _ = try LoomPluginMetadata.decode([String].self, from: bytes); return nil } catch { return error }
        }
        XCTAssertEqual((failure as? LoomCompilation.Failure)?.transient, true)
    }

    func testPackageOnMainThreadAsksForEveryMetadataMemberAtOnce() throws {
        let files = try manifest()
        let compile: LoomPluginPackage.Compile = { source, identifier, modules in
            try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: identifier)
        }
        XCTAssertThrowsError(try LoomPluginPackage(files: files, compile: compile)) { error in
            let pending = error as? LoomPluginMetadataPending
            XCTAssertEqual(Set(pending?.inputs ?? []), Set([files["plugin.json"]!, files["l10n/en.json"]!]))
        }
        XCTAssertEqual(requests.count, 0)
        XCTAssertNil(prepare(LoomPluginPackage.metadataInputs(files)))
        let package = try LoomPluginPackage(files: files, compile: compile)
        XCTAssertEqual(package.manifest.id, "org.example.metadata")
        XCTAssertEqual(package.localizedTable(locale: Locale(identifier: "en"))["plugin.reason"], "Keeps notes")
    }

    func testSignedExportOnMainThreadReadsItsOwnSignatureWithoutTheParser() throws {
        let files = try manifest()
        let compile: LoomPluginPackage.Compile = { source, identifier, modules in
            try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: identifier)
        }
        XCTAssertNil(prepare(LoomPluginPackage.metadataInputs(files)))
        let before = requests.count
        let export = try LoomPluginArchive.export(files: files, sign: { _ in LoomPluginSignature(keyID: "tests", signature: Data([1, 2, 3])) },
                                                  verifier: { signature, _ in
                                                      XCTAssertEqual(signature.signature, Data([1, 2, 3]))
                                                      return signature.keyID == "tests" ? "Tester" : ""
                                                  }, compile: compile)
        XCTAssertEqual(export.signer, "Tester")
        XCTAssertEqual(requests.count, before)
    }

    func testTypedValueDecodeNeedsNoParser() throws {
        let value: Value = .record(LoomRecord(["a": .string("1"), "b": .list([.int(2), .bool(true)])]))
        struct Shape: Decodable, Equatable {
            let a: String
            let b: [Shape.Item]
            enum Item: Decodable, Equatable {
                case int(Int)
                case bool(Bool)
                init(from decoder: Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    if let value = try? container.decode(Bool.self) { self = .bool(value) } else { self = .int(try container.decode(Int.self)) }
                }
            }
        }
        XCTAssertEqual(try LoomPluginMetadata.decode(Shape.self, from: value), Shape(a: "1", b: [.int(2), .bool(true)]))
        XCTAssertEqual(requests.count, 0)
    }

    func testManyConcurrentBackgroundDecodesComplete() throws {
        let inputs = (0..<64).map { Data(#"{"k":"\#($0)"}"#.utf8) }
        let background = DispatchGroup()
        let queue = DispatchQueue(label: "test.metadata.callers", attributes: .concurrent)
        let results = Counter()
        for (index, input) in inputs.enumerated() {
            queue.async(group: background) {
                if (try? LoomPluginMetadata.decode([String: String].self, from: input)) == ["k": "\(index)"] { results.increment() }
            }
        }
        XCTAssertEqual(background.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(results.count, inputs.count)
    }
}
