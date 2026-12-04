import CryptoKit
import LoomAssetServer
import LoomAssetWire
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import XCTest
@_spi(AssistantStudio) @_spi(LoomPluginTools) @testable import LoomPlugins

@available(macOS 10.15, *)
final class PluginEditedCopyTests: XCTestCase {
    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }
    private let id = "org.example.timer"
    private let publisher = Curve25519.Signing.PrivateKey()
    private var trust: LoomPluginInstallTrust { LoomPluginInstallTrust(publisherKey: publisher.publicKey.rawRepresentation) }
    private let store = LoomStore(backend: LoomStoreMemoryBackend())

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func fixture(version: String = "1.0.0", grants: [String] = ["messages.read", "clipboard"], text: String = "Fixture") throws -> [String: Data] {
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Timer", "author": "Example Publisher",
            "version": version, "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "extensions": [["id": "main", "point": LoomPluginPoint.settings.rawValue, "document": "main", "title": "Timer"]],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Fixture permission"] }
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]),
                "documents/main.loom": Data("Text(\"\(text)\")\n".utf8)]
    }

    private func signed(_ files: [String: Data]) throws -> LoomPluginPackage {
        var contents = files
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        contents["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID,
                                                                                  signature: publisher.signature(for: digest)))
        return try LoomPluginPackage(files: contents, verifier: trust.verifier, compile: compile)
    }

    private func registry(_ root: URL) throws -> LoomPluginRegistry {
        try LoomPluginRegistry(root: root, store: { [store] in store }, verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
    }

    private func installOriginal(_ registry: LoomPluginRegistry) throws -> LoomPluginRecord {
        let original = try signed(fixture())
        try registry.install(registry.prepare(original, replaceGrants: true), consent: ["messages.read"])
        return try XCTUnwrap(registry.record(id))
    }

    private func source(_ registry: LoomPluginRegistry) throws -> LoomPluginEditableSource {
        let done = expectation(description: "Read the verified original")
        var outcome: Result<LoomPluginEditableSource, Error>?
        registry.editableSource(id) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(outcome).get()
    }

    private func makeCopy(_ registry: LoomPluginRegistry, folder: URL) throws -> LoomPluginPackage {
        let original = try XCTUnwrap(registry.record(id))
        let source = try source(registry)
        let package = try LoomPluginPackage(files: source.files, development: true, compile: compile)
        try registry.installEditedCopy(package, folder: folder, of: original)
        return package
    }

    private func restore(_ registry: LoomPluginRegistry, useUpdate: Bool) throws -> URL? {
        let done = expectation(description: "Restore")
        var outcome: Result<URL?, Error>?
        registry.restoreOriginal(id, useUpdate: useUpdate) { outcome = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(outcome).get()
    }

    func testEditedCopyRunsInsteadOfTheSignedOriginalWithItsGrants() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)
        XCTAssertNotNil(original.signer)

        let source = try source(registry)
        XCTAssertNil(source.files["signature.json"])
        XCTAssertEqual(Set(source.files.keys), ["plugin.json", "documents/main.loom"])
        let copy = try makeCopy(registry, folder: folder)

        let record = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(record.digest, copy.digest)
        XCTAssertNil(record.signer)
        XCTAssertEqual(record.grants, ["messages.read"])
        XCTAssertEqual(record.developmentFolder, folder.standardizedFileURL)
        XCTAssertEqual(record.trust, .user)
        let origin = try XCTUnwrap(record.origin)
        XCTAssertEqual(origin.digest, original.digest)
        XCTAssertEqual(origin.signer, original.signer)
        XCTAssertEqual(origin.version.description, "1.0.0")
        XCTAssertEqual(origin.author, "Example Publisher")
        XCTAssertEqual(origin.grants, ["messages.read"])
        XCTAssertTrue(registry.isEditedCopy(id))
        XCTAssertThrowsError(try registry.installEditedCopy(copy, folder: folder, of: original))

        let restarted = try self.registry(root.appendingPathComponent("registry"))
        XCTAssertEqual(restarted.record(id)?.origin, origin)
        let ready = expectation(description: "The copy loads unsigned after a restart")
        restarted.didChange = { if restarted.activeRecords.first?.digest == copy.digest { ready.fulfill() } }
        restarted.loadPackage(id)
        wait(for: [ready], timeout: 5)
        restarted.didChange = nil
    }

    func testCopyCanNotGainPermissionsWithoutReview() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)

        let wider = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard", "contacts.read"]), development: true, compile: compile)
        XCTAssertThrowsError(try registry.installEditedCopy(wider, folder: folder, of: original)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("The copy asks for permissions the original doesn't have"))
        }
        XCTAssertEqual(registry.record(id)?.signer, original.signer)

        _ = try makeCopy(registry, folder: folder)
        let edited = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard", "contacts.read"], text: "Edited"),
                                           development: true, compile: compile)
        let plan = try registry.prepare(edited, developmentFolder: folder)
        XCTAssertEqual(plan.added, ["contacts.read"])
        XCTAssertFalse(plan.keepsEdits)
        XCTAssertThrowsError(try registry.installDevelopment(plan)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("An edited copy keeps the original's permissions; new ones need review"))
        }
        XCTAssertThrowsError(try registry.install(plan, consent: ["clipboard"]))
        XCTAssertEqual(registry.record(id)?.grants, ["messages.read"])
        try registry.install(plan, consent: ["contacts.read"])
        XCTAssertEqual(registry.record(id)?.digest, edited.digest)
        XCTAssertEqual(registry.record(id)?.origin?.digest, original.digest)
        XCTAssertEqual(registry.record(id)?.grants, ["messages.read", "contacts.read"])
        XCTAssertEqual(registry.record(id)?.origin?.grants, ["messages.read"])

        let elsewhere = root.appendingPathComponent("Projects/other", isDirectory: true)
        XCTAssertThrowsError(try registry.prepare(edited, developmentFolder: elsewhere)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("An edited copy of this plugin is installed from another folder"))
        }
        XCTAssertThrowsError(try registry.prepareStudioInstall(edited))
    }

    func testRestoreOriginalBringsBackTheVerifiedPackageWithoutRevokedOrNewGrants() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)
        let copy = try makeCopy(registry, folder: folder)
        let edited = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard", "contacts.read"], text: "Edited"),
                                           development: true, compile: compile)
        try registry.install(registry.prepare(edited, developmentFolder: folder), consent: ["contacts.read"])

        XCTAssertEqual(try restore(registry, useUpdate: false), folder.standardizedFileURL)
        let restored = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(restored.digest, original.digest)
        XCTAssertEqual(restored.signer, original.signer)
        XCTAssertEqual(restored.grants, ["messages.read"])
        XCTAssertNil(restored.origin)
        XCTAssertNil(restored.developmentFolder)
        XCTAssertEqual(copy.digest, original.digest)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("registry/\(id)-\(original.digest).package").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("registry/\(id)-\(edited.digest).edited.package").path))
        XCTAssertThrowsError(try restore(registry, useUpdate: false))

        _ = try makeCopy(registry, folder: folder)
        try registry.revoke("messages.read", plugin: id)
        XCTAssertEqual(registry.record(id)?.origin?.grants, [])
        _ = try restore(registry, useUpdate: false)
        XCTAssertEqual(registry.record(id)?.grants, [])
    }

    func testACopysFolderCanNotRunUnderAnotherIdAndBackgroundChangesDoNotBlockRestore() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)
        _ = try makeCopy(registry, folder: folder)
        XCTAssertEqual(registry.editedCopy(inFolder: folder)?.manifest.id, id)

        var files = try fixture()
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(files["plugin.json"])) as? [String: Any])
        manifest["id"] = "dev.timer-edited"
        files["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        let renamed = try LoomPluginPackage(files: files, development: true, compile: compile)
        XCTAssertThrowsError(try registry.prepare(renamed, developmentFolder: folder)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("This folder holds the edited copy of \(id); its id can't change"))
        }

        registry.notify(id, notice: "Background notice")
        XCTAssertEqual(try restore(registry, useUpdate: false), folder.standardizedFileURL)
        XCTAssertEqual(registry.record(id)?.digest, original.digest)
        XCTAssertNil(registry.editedCopy(inFolder: folder))
    }

    func testRestoreFailsClosedWhenTheKeptOriginalWasTamperedWith() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)
        let copy = try makeCopy(registry, folder: folder)
        let kept = root.appendingPathComponent("registry/\(id)-\(original.digest).package")
        try LoomPluginArchive.installedPayload(fixture(text: "Swapped")).write(to: kept)
        XCTAssertThrowsError(try restore(registry, useUpdate: false))
        XCTAssertEqual(registry.record(id)?.digest, copy.digest)
        XCTAssertNotNil(registry.record(id)?.origin)
    }

    func testPublisherUpdateKeepsTheEditsUntilTheUserSwitches() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registry = try registry(root.appendingPathComponent("registry"))
        let original = try installOriginal(registry)
        let copy = try makeCopy(registry, folder: folder)

        let update = try signed(fixture(version: "1.1.0", grants: ["messages.read", "clipboard", "store"], text: "Publisher fix"))
        let plan = try registry.prepare(update)
        XCTAssertTrue(plan.keepsEdits)
        XCTAssertEqual(plan.added, ["store"])
        try registry.install(plan, consent: [])
        let record = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(record.digest, copy.digest)
        XCTAssertEqual(record.developmentFolder, folder.standardizedFileURL)
        XCTAssertEqual(record.origin?.digest, original.digest)
        XCTAssertEqual(record.origin?.update?.version.description, "1.1.0")
        XCTAssertEqual(record.origin?.update?.digest, update.digest)
        XCTAssertEqual(record.origin?.update?.grants, ["messages.read"])

        XCTAssertThrowsError(try registry.prepare(update)) {
            XCTAssertEqual($0 as? LoomPluginError, .denied("Updates require the same publisher and a higher version"))
        }
        XCTAssertThrowsError(try registry.prepare(signed(fixture(version: "0.9.0"))))
        XCTAssertThrowsError(try registry.prepare(LoomPluginPackage(files: fixture(version: "2.0.0"), compile: compile))) {
            XCTAssertEqual($0 as? LoomPluginInstallFailure, .localSignature)
        }

        try registry.dismissUpdate(id)
        XCTAssertEqual(registry.record(id)?.origin?.update?.dismissed, true)

        let done = expectation(description: "Read the kept sources")
        var sources: (original: [String: Data], update: [String: Data])?
        registry.keptSources(id) { sources = try? $0.get(); done.fulfill() }
        wait(for: [done], timeout: 5)
        let kept = try XCTUnwrap(sources)
        XCTAssertNil(kept.update["signature.json"])
        let diff = LoomPluginSourceDiff.unified(from: kept.original, to: kept.update)
        XCTAssertTrue(diff.contains("-Text(\"Fixture\")"), diff)
        XCTAssertTrue(diff.contains("+Text(\"Publisher fix\")"), diff)
        XCTAssertTrue(diff.contains("--- a/documents/main.loom"), diff)

        XCTAssertEqual(try restore(registry, useUpdate: true), folder.standardizedFileURL)
        let switched = try XCTUnwrap(registry.record(id))
        XCTAssertEqual(switched.digest, update.digest)
        XCTAssertEqual(switched.signer, original.signer)
        XCTAssertEqual(switched.manifest.version.description, "1.1.0")
        XCTAssertEqual(switched.grants, ["messages.read"])
        XCTAssertNil(switched.origin)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("registry/\(id)-\(original.digest).package").path))
    }

    func testForgedOriginInTheIndexFailsClosed() throws {
        let root = try temporaryDirectory()
        let folder = root.appendingPathComponent("Projects/timer-edited", isDirectory: true)
        let registryRoot = root.appendingPathComponent("registry")
        let registry = try registry(registryRoot)
        _ = try installOriginal(registry)
        _ = try makeCopy(registry, folder: folder)
        let indexURL = registryRoot.appendingPathComponent("index.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        var records = try XCTUnwrap(index["records"] as? [String: Any])
        var record = try XCTUnwrap(records[id] as? [String: Any])
        record["signer"] = "developer:Forged"
        records[id] = record
        index["records"] = records
        try JSONSerialization.data(withJSONObject: index).write(to: indexURL)
        XCTAssertThrowsError(try self.registry(registryRoot))
    }

    func testSourceDiffShowsHunksWithContext() {
        let old = ["documents/main.loom": Data("a\nb\nc\nd\ne\nf\ng\nh\n".utf8), "assets/icon.png": Data([1, 2])]
        let new = ["documents/main.loom": Data("a\nb\nc\nD\ne\nf\ng\nh\n".utf8), "l10n/en.json": Data("{}".utf8), "signature.json": Data("x".utf8)]
        let diff = LoomPluginSourceDiff.unified(from: old, to: new)
        XCTAssertEqual(diff, """
            Binary assets/icon.png removed
            --- a/documents/main.loom
            +++ b/documents/main.loom
            @@ -1,7 +1,7 @@
             a
             b
             c
            -d
            +D
             e
             f
             g
            --- /dev/null
            +++ b/l10n/en.json
            @@ -1,0 +1,1 @@
            +{}
            """)
        XCTAssertEqual(LoomPluginSourceDiff.unified(from: old, to: old), "")
    }
}
