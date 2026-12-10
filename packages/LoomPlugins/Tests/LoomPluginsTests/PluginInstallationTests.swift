import LoomAssetWire
import LoomCMSVerifierServer
import AppKit
import CryptoKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
@_spi(LoomTools) import LoomUI
import Security
import XCTest
import LoomAssetServer
@_spi(AssistantStudio) @_spi(LoomPluginTools) @testable import LoomPlugins

@available(macOS 10.15, *)
final class PluginInstallationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    private func temporaryDirectory() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: path) }
        return path
    }

    private func signed(_ files: [String: Data], key: Curve25519.Signing.PrivateKey,
                        id: String = LoomPluginInstallTrust.publisherKeyID) throws -> [String: Data] {
        var contents = files
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        contents["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: id, signature: key.signature(for: digest)))
        return contents
    }

    func testRepositorySearchLinkAndInstallUseVerifiedIndexAndArchive() throws {
        let folder = fixtures.appendingPathComponent("ReviewNetwork")
        let files = try LoomPluginPackage.readFiles(folder)
        let manifest = try LoomPluginPackage(folder: folder, compile: compile).manifest
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                               version: manifest.version, digest: LoomPluginPackage.hash(files))
        let payload = try JSONEncoder().encode(LoomPluginRepository.Index(format: 1, entries: [entry]))
        let publisher = Curve25519.Signing.PrivateKey()
        let unrelated = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: publisher.publicKey.rawRepresentation)
        let base = URL(string: "https://plugins.example.com/releases")!
        let root = try temporaryDirectory()
        let index = root.appendingPathComponent("index.json")
        let archivePath = "packages/" + entry.id + "/" + entry.version.description + ".loomplugin"
        let archive = root.appendingPathComponent(archivePath)
        try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        var requests: [String] = []
        let repository = LoomPluginRepository(base: base, verify: try XCTUnwrap(trust.official)) { url, limit, done in
            let path = String(url.path.dropFirst(base.path.count + 1))
            requests.append(path)
            done(Result {
                let data = try Data(contentsOf: root.appendingPathComponent(path))
                XCTAssertLessThanOrEqual(data.count, limit)
                return data
            })
            return {}
        }
        func writeIndex(_ data: Data, signedBy key: Curve25519.Signing.PrivateKey, signedPayload: Data? = nil) throws {
            let input = LoomPluginRepository.indexSignatureInput(signedPayload ?? data)
            let signature = try LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: key.signature(for: input))
            try JSONEncoder().encode(LoomPluginRepository.Envelope(payload: data, signature: signature)).write(to: index)
        }
        func readIndex() throws -> [LoomPluginRepository.Entry] {
            var result: Result<[LoomPluginRepository.Entry], Error>?
            _ = repository.index { result = $0 }
            return try XCTUnwrap(result).get()
        }
        func download() throws -> LoomPluginPackage {
            var result: Result<Data, Error>?
            _ = repository.archive(entry) { result = $0 }
            return try repository.package(XCTUnwrap(result).get(), entry: entry, compile: compile)
        }
        try writeIndex(payload, signedBy: publisher)
        try LoomPluginArchive.make(signed(files, key: publisher)).write(to: archive)
        let entries = try readIndex()
        XCTAssertEqual(try repository.query("network", in: entries), [entry])
        XCTAssertEqual(try repository.query("fixture publisher", in: entries), [entry])
        XCTAssertEqual(try repository.query(repository.link(entry.id).absoluteString, in: entries), [entry])
        XCTAssertThrowsError(try repository.query("https://elsewhere.example.com/plugins/" + entry.id, in: entries))
        XCTAssertThrowsError(try repository.query(repository.link(entry.id).absoluteString + "?url=https://example.com", in: entries))
        let package = try download()
        XCTAssertEqual(requests, ["index.json", archivePath])
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root.appendingPathComponent("installed"), store: { store },
                                              verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
        let plan = try registry.prepare(package, replaceGrants: true)
        var consent = LoomPluginReviewConsent(offered: plan.added, required: manifest.requiredGrants)
        XCTAssertEqual(consent.grants, ["messages.read"])
        consent.toggle("network:status.example.com")
        consent.toggle("network:elsewhere.example.com")
        try registry.install(plan, consent: consent.grants)
        XCTAssertEqual(registry.record(entry.id)?.grants, ["messages.read", "network:status.example.com"])

        try writeIndex(payload, signedBy: unrelated)
        XCTAssertThrowsError(try readIndex())
        try writeIndex(payload + Data(" ".utf8), signedBy: publisher, signedPayload: payload)
        XCTAssertThrowsError(try readIndex())
        try LoomPluginArchive.make(signed(files, key: unrelated)).write(to: archive)
        XCTAssertThrowsError(try download())
        var tampered = try signed(files, key: publisher)
        tampered["documents/main.loom"]?.append(Data("\n".utf8))
        try LoomPluginArchive.make(tampered).write(to: archive)
        XCTAssertThrowsError(try download())
        var changed = files
        changed["documents/main.loom"]?.append(Data("\n".utf8))
        try LoomPluginArchive.make(signed(changed, key: publisher)).write(to: archive)
        XCTAssertThrowsError(try download())
    }

    func testADevelopmentFolderInstallsUnsignedWhereSignedPackagesAreRequired() throws {
        let root = try temporaryDirectory()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let trust = LoomPluginInstallTrust(publisherKey: nil)
        let registry = try LoomPluginRegistry(root: root.appendingPathComponent("registry"), store: { store }, verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compile)
        let package = try LoomPluginPackage(files: fixture(id: "dev.notes", point: .messageMenu), compile: compile)
        XCTAssertThrowsError(try registry.prepare(package)) {
            XCTAssertEqual($0 as? LoomPluginInstallFailure, .localSignature)
        }
        let folder = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = try registry.prepare(package, developmentFolder: folder)
        _ = try registry.installDevelopment(plan)
        XCTAssertEqual(registry.record(package.manifest.id)?.developmentFolder?.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(registry.record(package.manifest.id)?.trust, .user)
    }

    func testStudioPlanIsAccountLocalAndExportsNeedAnExternalSignature() throws {
        let root = try temporaryDirectory()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let trust = LoomPluginInstallTrust(publisherKey: nil)
        func registry(_ name: String) throws -> LoomPluginRegistry {
            try LoomPluginRegistry(root: root.appendingPathComponent(name), store: { store }, verifier: trust.verifier,
                                   requireTrustedInstall: true, compile: compile)
        }
        let account = try registry("first")
        let other = try registry("second")
        let package = try LoomPluginPackage(files: fixture(id: "assistant.notes", point: .messageMenu), compile: compile)
        let plan = try account.prepareStudioInstall(package)
        XCTAssertThrowsError(try other.install(plan, consent: []))
        XCTAssertTrue(account.records.isEmpty)
        XCTAssertThrowsError(try account.prepare(package))
        try account.install(plan, consent: [])
        XCTAssertEqual(account.record(package.manifest.id)?.digest, package.digest)
        XCTAssertNil(account.record(package.manifest.id)?.signer)

        let file = root.appendingPathComponent("notes.loomplugin")
        try LoomPluginArchive.export(files: package.files, compile: compile).archive.write(to: file)
        let bytes = try Data(contentsOf: file)
        let copy = try LoomPluginPackage(archive: bytes, compile: compile)
        XCTAssertEqual(copy.digest, package.digest)
        XCTAssertNil(copy.files["signature.json"])
        XCTAssertThrowsError(try trust.local(bytes, compile: compile)) {
            XCTAssertEqual($0 as? LoomPluginInstallFailure, .localSignature)
        }
        XCTAssertThrowsError(try other.prepare(copy))
        let restarted = try registry("first")
        let ready = expectation(description: "Reload the approved studio package")
        restarted.didChange = { if restarted.activeRecords.first?.digest == package.digest { ready.fulfill() } }
        wait(for: [ready], timeout: 3)
        restarted.didChange = nil
    }

    func testStudioSheetShowsAttributionAndRequiresUserInput() throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store }, requireTrustedInstall: true, compile: compile)
        let package = try LoomPluginPackage(files: fixture(id: "assistant.notes", grants: ["clipboard"], point: .sidePanel), compile: compile)
        let plan = try registry.prepareStudioInstall(package)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: root.appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, localize: {
            ["Plugins.InstallTitle": "Install %@?", "Plugins.ExtensionPoints": "Appears in %@", "Plugins.Point.sidePanel": "chat sidebar"][$0] ?? $0
        }, dock: { _, _ in false })
        let finished = expectation(description: "Sheet cancellation")
        interface.installReviewed(plan, attribution: "Made by Dictator") { result in
            if case let .failure(error) = result { XCTAssertEqual(error as? LoomPluginError, .denied("The user declined")) }
            else { XCTFail("Cancelled sheet installed a package") }
            finished.fulfill()
        }
        let deadline = Date(timeIntervalSinceNow: 3)
        while interface.interaction == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        let view = try XCTUnwrap(interface.interaction?.view)
        XCTAssertEqual(view.runtime.value(of: "heading")?.asString, "Install Fixture?")
        XCTAssertEqual(view.runtime.value(of: "signer")?.asString, "Made by Dictator")
        XCTAssertEqual(view.runtime.value(of: "points")?.asString, "Appears in Fixture — chat sidebar")
        XCTAssertEqual(view.element(id: "grant:clipboard")?.style.value, 0)
        view.onEmit?("accept", [])
        XCTAssertTrue(registry.records.isEmpty)
        view.onEmit?("cancel", [])
        wait(for: [finished], timeout: 3)
        XCTAssertTrue(registry.records.isEmpty)
    }

    func testLocalArchivesRequireTheAppCertificateOrTheTelegramKey() throws {
        let files = try fixture()
        let publisher = Curve25519.Signing.PrivateKey()
        let rogue = Curve25519.Signing.PrivateKey()
        let folder = try temporaryDirectory()
        let message = folder.appendingPathComponent("digest")
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        try digest.write(to: message)

        func openssl(_ args: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = args
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }

        func certificate(named name: String) throws -> (SecCertificate, Data) {
            try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                         "-subj", "/CN=Fixture Developer/OU=SAME_TEAM", "-keyout", name + ".key", "-out", name + ".pem"])
            try openssl(["x509", "-in", name + ".pem", "-outform", "DER", "-out", name + ".der"])
            try openssl(["cms", "-sign", "-binary", "-nodetach", "-in", "digest", "-signer", name + ".pem",
                         "-inkey", name + ".key", "-outform", "DER", "-out", name + ".cms"])
            let raw = try Data(contentsOf: folder.appendingPathComponent(name + ".der"))
            let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, raw as CFData))
            return (cert, try Data(contentsOf: folder.appendingPathComponent(name + ".cms")))
        }

        let (appCert, goodSignature) = try certificate(named: "app")
        let (_, otherSignature) = try certificate(named: "other")
        let trust = LoomPluginInstallTrust(official: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: publisher.publicKey])) { signature, signedDigest in
            guard LoomCMSVerifier.verifySignature(signature.signature, digest: signedDigest, certificate: SecCertificateCopyData(appCert) as Data),
                  let record = LoomCMSSignerExtractor.record(signature.signature).flatMap({ LoomCMSSignerRecord.decode($0.encoded) }),
                  let key = SecCertificateCopyKey(appCert),
                  LoomPluginDeveloperVerifier.accepts(record, digest: signedDigest, key: key) else {
                throw LoomPluginInstallFailure.localSignature
            }
            return "developer:fixture"
        }
        func local(_ files: [String: Data]) throws -> LoomPluginPackage {
            try trust.local(LoomPluginArchive.make(files), compile: compile)
        }
        func withCMS(_ signature: Data) throws -> [String: Data] {
            var copy = files
            copy["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.developerKeyID, signature: signature))
            return copy
        }
        XCTAssertNoThrow(try local(signed(files, key: publisher)))
        XCTAssertEqual(try local(withCMS(goodSignature)).signer, "developer:fixture")
        XCTAssertThrowsError(try local(withCMS(otherSignature)))
        XCTAssertThrowsError(try local(signed(files, key: rogue)))
        XCTAssertThrowsError(try local(files))
        let changedDigest = Data(repeating: 2, count: 32)
        XCTAssertFalse(LoomCMSVerifier.verifySignature(goodSignature, digest: changedDigest, certificate: SecCertificateCopyData(appCert) as Data))
        var tampered = try withCMS(goodSignature)
        tampered["documents/main.loom"]?.append(Data("\n".utf8))
        XCTAssertThrowsError(try local(tampered))
    }

    func testDeveloperCMSRecordIsCheckedWithThePinnedKeyInTheApp() throws {
        let folder = try temporaryDirectory()
        let digest = Data((0..<32).map { UInt8($0) })
        try digest.write(to: folder.appendingPathComponent("digest"))
        func openssl(_ args: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            process.arguments = args
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, args.joined(separator: " "))
        }
        func sign(_ name: String, _ extra: [String]) throws -> Data {
            try openssl(["cms", "-sign", "-binary", "-nodetach", "-md", "sha256", "-in", "digest", "-signer", name + ".pem",
                         "-inkey", name + ".key", "-outform", "DER", "-out", "out.cms"] + extra)
            return try Data(contentsOf: folder.appendingPathComponent("out.cms"))
        }
        func key(_ name: String) throws -> SecKey {
            try openssl(["x509", "-in", name + ".pem", "-outform", "DER", "-out", name + ".der"])
            let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, try Data(contentsOf: folder.appendingPathComponent(name + ".der")) as CFData))
            return try XCTUnwrap(SecCertificateCopyKey(certificate))
        }
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=App", "-keyout", "app.key", "-out", "app.pem"])
        try openssl(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=Other", "-keyout", "other.key", "-out", "other.pem"])
        try openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "ec.key"])
        try openssl(["req", "-x509", "-new", "-key", "ec.key", "-days", "1", "-subj", "/CN=EC", "-out", "ec.pem"])
        let appKey = try key("app")
        let ecKey = try key("ec")
        for (name, extra, pinned) in [("app", [String](), appKey), ("app", ["-noattr"], appKey), ("app", ["-stream"], appKey), ("ec", [], ecKey)] {
            let signature = try sign(name, extra)
            let record = try XCTUnwrap(LoomCMSSignerExtractor.record(signature).flatMap { LoomCMSSignerRecord.decode($0.encoded) }, "\(name) \(extra)")
            XCTAssertEqual(record.signedAttributes == nil, extra == ["-noattr"])
            XCTAssertTrue(LoomPluginDeveloperVerifier.accepts(record, digest: digest, key: pinned), "\(name) \(extra)")
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(record, digest: Data(repeating: 7, count: 32), key: pinned))
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(record, digest: digest, key: pinned == appKey ? ecKey : appKey))
            var flipped = record.signature
            flipped[flipped.count / 2] ^= 1
            let forged = try XCTUnwrap(LoomCMSSignerRecord(algorithm: record.algorithm, signature: flipped, signedAttributes: record.signedAttributes))
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(forged, digest: digest, key: pinned))
            if let attributes = record.signedAttributes {
                let stripped = try XCTUnwrap(LoomCMSSignerRecord(algorithm: record.algorithm, signature: record.signature, signedAttributes: nil))
                XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(stripped, digest: digest, key: pinned))
                XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(LoomCMSSignerRecord(algorithm: record.algorithm, signature: record.signature,
                                                                                         signedAttributes: Data([0x31, 0x00]))!, digest: digest, key: pinned))
                XCTAssertGreaterThan(attributes.count, 2)
            }
        }
        let other = try LoomCMSSignerExtractor.record(sign("other", []))
        XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(try XCTUnwrap(other), digest: digest, key: appKey))
    }

    func testStaticAndMockSimulationIdentifyRiskCombinations() throws {
        let benign = try LoomPluginPackage(files: fixture(), compile: compile)
        let safe = try review(benign)
        XCTAssertEqual(safe.assessment(for: []).severity, .low)
        XCTAssertTrue(safe.observed.isEmpty)
        let network = try LoomPluginPackage(folder: fixtures.appendingPathComponent("ReviewNetwork"), compile: compile)
        let critical = try review(network)
        let assessment = critical.assessment(for: network.manifest.requestedGrants)
        XCTAssertEqual(critical.assessment(for: network.manifest.requiredGrants).severity, .moderate)
        XCTAssertEqual(assessment.severity, .critical)
        XCTAssertEqual(assessment.findings.first?.key, "MessagesNetwork")
        XCTAssertEqual(assessment.findings.first?.arguments, ["status.example.com"])
        XCTAssertEqual(critical.targets, ["status.example.com"])
        XCTAssertTrue(critical.observed.isSuperset(of: ["telegram.messages.get", "network.get"]))
        XCTAssertTrue(critical.referenced.isSuperset(of: ["telegram.messages.get", "network.get"]))
        let clipboard = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard", "contacts.read"], source: """
            import telegram
            import plugin
            state message = nil from telegram.messages.get(id: "message:2:42:0:7")
            Button("Copy") { plugin.copyText(message.text) }
            """), compile: compile)
        let high = try review(clipboard)
        XCTAssertEqual(high.assessment(for: clipboard.manifest.requestedGrants).severity, .high)
        XCTAssertTrue(high.observed.contains("plugin.copyText"))
        XCTAssertEqual(high.unused, ["contacts.read"])
        XCTAssertTrue(high.assessment(for: clipboard.manifest.requestedGrants).findings.contains { $0.key == "ReadClipboard" })
        XCTAssertTrue(high.assessment(for: clipboard.manifest.requestedGrants).findings.contains { $0.key == "Unused" })
        XCTAssertFalse(high.assessment(for: ["messages.read"]).findings.contains { $0.key == "Unused" })
        let event = try LoomPluginPackage(files: fixture(grants: ["messages.read", "messages.write"], point: .newMessage, source: """
            import telegram
            state context = [:]
            on invoke(input) {
                let result = await telegram.write.sendText(input.peerId, "Fixture")
            }
            Text("Fixture")
            """), compile: compile)
        let background = try review(event)
        XCTAssertEqual(background.assessment(for: event.manifest.requestedGrants).severity, .high)
        XCTAssertTrue(background.assessment(for: event.manifest.requestedGrants).findings.contains { $0.key == "WriteEvents" })
        XCTAssertEqual(background.extensionPoints, [.newMessage])
        XCTAssertTrue(background.observed.contains("telegram.write.sendText"))
    }

    func testSignedUpdateReviewsAllGrantsAndRejectsStaleApproval() throws {
        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: temporaryDirectory(), store: { store }, verifier: trust.verifier,
                                              requireTrustedInstall: true, compile: compile)
        let unsigned = try LoomPluginPackage(files: fixture(grants: ["messages.read"]), compile: compile)
        XCTAssertThrowsError(try registry.prepare(unsigned))
        let first = try LoomPluginPackage(files: signed(unsigned.files, key: key), verifier: trust.verifier, compile: compile)
        try registry.install(registry.prepare(first, replaceGrants: true), consent: ["messages.read"])
        let update = try LoomPluginPackage(files: signed(fixture(version: "1.0.1", grants: ["messages.read", "clipboard"]), key: key),
                                           verifier: trust.verifier, compile: compile)
        let plan = try registry.prepare(update, replaceGrants: true)
        XCTAssertEqual(plan.added, ["messages.read", "clipboard"])
        XCTAssertEqual(registry.record(first.manifest.id)?.grants, ["messages.read"])
        try registry.revoke("messages.read", plugin: first.manifest.id)
        XCTAssertThrowsError(try registry.install(plan, consent: ["clipboard"]))
        try registry.install(registry.prepare(update, replaceGrants: true), consent: ["clipboard"])
        XCTAssertEqual(registry.record(first.manifest.id)?.grants, ["clipboard"])
    }

    func testLinkAndClipboardDeclarationsAndDestinationGrant() throws {
        let source = """
            import plugin
            Button("Open") {
                let result = await plugin.openURL("https://docs.example.com/guide")
            }
            """
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(source: source), compile: compile))
        let files = try fixture(grants: ["links:docs.example.com", "links:telegram"], source: source)
        let package = try LoomPluginPackage(files: files, compile: compile)
        XCTAssertEqual(package.manifest.requestedGrants, ["links:docs.example.com", "links:telegram"])
        let url = try XCTUnwrap(URL(string: "https://docs.example.com/guide"))
        XCTAssertNil(LoomPluginRuntime.linkGrant(for: url, grants: []))
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: url, grants: package.manifest.requestedGrants), "links:docs.example.com")
        XCTAssertNil(LoomPluginRuntime.linkGrant(for: URL(string: "https://other.example.com")!, grants: package.manifest.requestedGrants))
        XCTAssertNil(LoomPluginRuntime.linkGrant(for: URL(string: "tg://resolve?domain=test")!, grants: ["links:*"]))
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: URL(string: "tg://join?invite=abc")!, grants: ["links:telegram"]), "links:telegram")
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: URL(string: "https://t.me/durov")!, grants: ["links:telegram"]), "links:telegram")
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: URL(string: "https://telegram.dog/durov")!, grants: ["links:telegram"]), "links:telegram")
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: URL(string: "https://t.me/durov")!, grants: ["links:t.me"]), "links:t.me")
        XCTAssertNil(LoomPluginRuntime.linkGrant(for: URL(string: "https://durov.t.me")!, grants: ["links:telegram"]))
        XCTAssertEqual(LoomPluginRuntime.linkGrant(for: URL(string: "https://durov.t.me")!, grants: ["links:*"]), "links:*")
        XCTAssertFalse(LoomPluginRuntime.isTelegramLink(URL(string: "https://durov.t.me")!))
        XCTAssertNil(LoomPluginRuntime.linkGrant(for: URL(string: "https://example.com")!, grants: ["links:telegram"]))
        XCTAssertTrue(LoomPluginRuntime.isTelegramLink(URL(string: "https://T.me/durov")!))
        XCTAssertFalse(LoomPluginRuntime.isTelegramLink(URL(string: "https://core.telegram.org")!))
        let telegramWeb = try fixture(grants: ["links:telegram"], source: "import plugin\nButton(\"Open\") { let opened = await plugin.openURL(\"https://t.me/durov\") }")
        XCTAssertNoThrow(try LoomPluginPackage(files: telegramWeb, compile: compile))
        let clipboard = try fixture(source: "import plugin\nButton(\"Copy\") { plugin.copyText(\"Fixture\") }")
        XCTAssertThrowsError(try LoomPluginPackage(files: clipboard, compile: compile))
    }

    func testInstallSheetGatesRequiredGrantsAndReassessesTheOptionalSelection() throws {
        _ = NSApplication.shared
        let folder = try temporaryDirectory()
        let fixture = try LoomPluginPackage.readFiles(fixtures.appendingPathComponent("ReviewNetwork"))
        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let archive = try LoomPluginArchive.make(signed(fixture, key: key))
        let repository = LoomPluginRepository(base: URL(string: "https://plugins.example.com")!, verify: try XCTUnwrap(trust.official)) { _, _, complete in
            complete(.success(archive))
            return {}
        }
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: XCTUnwrap(fixture["plugin.json"]))
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                               version: manifest.version, digest: LoomPluginPackage.hash(fixture))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: folder.appendingPathComponent("registry"), store: { store },
                                              verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: .titled,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let phrase = "I understand the risks and want to install this plugin anyway"
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: folder.appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: trust, localize: {
            $0 == "Plugins.ConfirmationPhrase" ? phrase : $0
        }, dock: { _, _ in false })
        defer { interface.dismiss() }
        interface.download(entry, from: repository)
        let deadline = Date(timeIntervalSinceNow: 3)
        while interface.interaction == nil, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let realSheet = try XCTUnwrap(interface.interaction?.view)
        XCTAssertEqual(realSheet.element(id: "grant:messages.read")?.style.value, 1)
        XCTAssertEqual(realSheet.element(id: "grant:network:status.example.com")?.style.value, 0)
        realSheet.onEmit?("grant", [.string("network:status.example.com")])
        realSheet.onEmit?("accept", [])
        realSheet.handle("primary")
        realSheet.updateNow()
        XCTAssertEqual(realSheet.element(id: "grant:network:status.example.com")?.style.value, 1)
        XCTAssertTrue(registry.records.isEmpty, "the selection changes freely, but only a hardware click on Install installs")
        func sheet(for package: LoomPluginPackage, in registry: LoomPluginRegistry) throws -> (LoomView, LoomPluginInterface.ReviewSheet) {
            let plan = try registry.prepare(package, replaceGrants: true)
            let presentation = interface.makeReviewSheet(plan, review: try review(package), attribution: nil)
            let sheet = LoomPluginInterface.view("plugin.install", theme: .light, state: presentation.state,
                                                 size: NSSize(width: 440, height: 1200), media: presentation.media)
            presentation.attach(sheet)
            sheet.onEmit = { _ = presentation.update($0, $1) }
            sheet.handle("appear")
            sheet.updateNow()
            return (sheet, presentation)
        }
        func click(_ sheet: LoomView, _ id: String) throws {
            XCTAssertTrue(sheet.automationTap(try XCTUnwrap(sheet.element(id: id))))
            sheet.updateNow()
        }
        func installEnabled(_ sheet: LoomView) -> Bool { sheet.runtime.value(of: "accepted") == .bool(true) }
        func installButton(_ sheet: LoomView) -> LoomRecord {
            guard case let .record(fields)? = sheet.runtime.value(of: "button") else { return LoomRecord([:]) }
            return fields
        }

        let (official, officialPresentation) = try sheet(for: try repository.package(archive, entry: entry, compile: compile), in: registry)
        defer { official.onEmit = nil }
        XCTAssertNil(official.element(id: "accept"), "Install is the modal's pinned button, not part of the scrolling content")
        XCTAssertEqual(official.runtime.document.meta["button"]?.asString, "Plugins.Install")
        XCTAssertEqual(official.runtime.document.meta["buttonEnabled"]?.asString, "accepted")
        XCTAssertEqual(installButton(official)["title"], .string("Plugins.Install"))
        XCTAssertEqual(installButton(official)["destructive"], .bool(false))
        XCTAssertTrue(installEnabled(official))
        try click(official, "grant:network:status.example.com")
        XCTAssertNil(official.element(id: "phraseHint"), "an officially signed plugin only warns about high risk")
        XCTAssertTrue(installEnabled(official))
        XCTAssertEqual(installButton(official)["destructive"], .bool(true), "a high-risk selection turns the pinned Install red")
        XCTAssertEqual(officialPresentation.acceptedGrants(), ["messages.read", "network:status.example.com"])

        let developerTrust = LoomPluginInstallTrust(official: nil) { _, _ in "developer:fixture" }
        var developerFiles = fixture
        developerFiles["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.developerKeyID, signature: Data([1])))
        let developerPackage = try LoomPluginPackage(files: developerFiles, verifier: developerTrust.verifier, compile: compile)
        XCTAssertEqual(developerPackage.signer, "developer:fixture")
        let developerRegistry = try LoomPluginRegistry(root: folder.appendingPathComponent("developer-registry"), store: { store },
                                                       verifier: developerTrust.verifier, requireTrustedInstall: true, compile: compile)
        let (developer, _) = try sheet(for: developerPackage, in: developerRegistry)
        defer { developer.onEmit = nil }
        try click(developer, "grant:network:status.example.com")
        XCTAssertNil(developer.element(id: "phraseHint"), "a file signed with the app's own certificate is only warned about too")
        XCTAssertTrue(installEnabled(developer))

        var unsignedFiles = fixture
        unsignedFiles["signature.json"] = nil
        let unsignedPackage = try LoomPluginPackage(files: unsignedFiles, verifier: nil, compile: compile)
        XCTAssertNil(unsignedPackage.signer)
        let unsignedRegistry = try LoomPluginRegistry(root: folder.appendingPathComponent("unsigned-registry"), store: { store },
                                                      requireTrustedInstall: false, compile: compile)
        let (sheet, presentation) = try sheet(for: unsignedPackage, in: unsignedRegistry)
        defer { sheet.onEmit = nil }
        func click(_ id: String) throws { try click(sheet, id) }
        func installDisabled() -> Bool { !installEnabled(sheet) }
        XCTAssertEqual(sheet.element(id: "grant:messages.read")?.style.value, 1)
        XCTAssertEqual(sheet.element(id: "grant:network:status.example.com")?.style.value, 0)
        XCTAssertFalse(installDisabled())
        XCTAssertNil(sheet.element(id: "phraseHint"))
        try click("grant:messages.read")
        XCTAssertTrue(installDisabled())
        XCTAssertNotNil(sheet.element(id: "requiredExplanation"))
        XCTAssertNil(presentation.acceptedGrants())
        try click("grant:messages.read")
        XCTAssertFalse(installDisabled())
        try click("grant:network:status.example.com")
        XCTAssertTrue(installDisabled())
        XCTAssertFalse(try XCTUnwrap(sheet.element(id: "phraseHint")).style.selectable)
        func field(in view: NSView) -> LoomPluginConfirmationField? {
            (view as? LoomPluginConfirmationField) ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        let field = try XCTUnwrap(field(in: sheet))
        for character in phrase.lowercased() {
            field.insertText(String(character), replacementRange: field.selectedRange())
        }
        sheet.updateNow()
        XCTAssertFalse(installDisabled())
        field.insertText(" ", replacementRange: field.selectedRange())
        sheet.updateNow()
        XCTAssertTrue(installDisabled())
        try click("grant:network:status.example.com")
        XCTAssertNil(sheet.element(id: "phraseHint"))
        XCTAssertFalse(installDisabled())
        XCTAssertEqual(presentation.acceptedGrants(), ["messages.read"])
        XCTAssertTrue(registry.records.isEmpty)
        runtime.setAvailable(false)
        XCTAssertTrue(registry.records.isEmpty)
    }

    func testOptionalGrantsChosenOnNativeSwitchesAreInstalledAndShownOn() throws {
        _ = NSApplication.shared
        final class NativeSwitch: LoomNativeControl {
            let view = NSView()
            let changed: (Value) -> Void
            init(_ changed: @escaping (Value) -> Void) { self.changed = changed }
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        }
        var switches: [String: NativeSwitch] = [:]
        let previousNatives = LoomSandboxNatives.installed
        LoomSandboxNatives.installed = LoomSandboxNatives(controls: [.toggle], makeControl: { element, changed in
            let control = NativeSwitch(changed)
            switches[element.style.id] = control
            return control
        })
        defer { LoomSandboxNatives.installed = previousNatives }

        let folder = try temporaryDirectory()
        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey.rawRepresentation)
        let files = try fixture(grants: ["messages.read", "audio", "profile.read", "clipboard"], required: ["messages.read"])
        let archive = try LoomPluginArchive.make(signed(files, key: key))
        let repository = LoomPluginRepository(base: URL(string: "https://plugins.example.com")!, verify: try XCTUnwrap(trust.official)) { _, _, complete in
            complete(.success(archive))
            return {}
        }
        let manifest = try JSONDecoder().decode(LoomPluginManifest.self, from: XCTUnwrap(files["plugin.json"]))
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                               version: manifest.version, digest: LoomPluginPackage.hash(files))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: folder.appendingPathComponent("registry"), store: { store },
                                              verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 900), styleMask: .titled,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: folder.appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, trust: trust, dock: { _, _ in false })
        defer { interface.dismiss() }
        interface.presentModal = { request, event, closed in
            let view = LoomPluginInterface.view(request.id, theme: .light, state: request.state, size: NSSize(width: 480, height: 900),
                                                media: request.media, natives: true)
            view.onEmit = event
            view.handle("appear")
            window.contentView = view
            view.updateNow()
            return LoomPluginModalPresentation(view: view, close: closed)
        }
        func mouseUp() throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        func allowed(_ grants: Value?) -> [String: Bool] {
            var result: [String: Bool] = [:]
            for case let .record(fields) in grants?.asList ?? [] {
                if let id = fields["id"]?.asString { result[id] = fields["allowed"] == .bool(true) }
            }
            return result
        }

        interface.download(entry, from: repository)
        let deadline = Date(timeIntervalSinceNow: 3)
        while interface.interaction == nil, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let review = try XCTUnwrap(interface.interaction?.view)
        review.updateNow()
        XCTAssertEqual(allowed(review.runtime.value(of: "grants")),
                       ["messages.read": true, "audio": false, "profile.read": false, "clipboard": false])
        try XCTUnwrap(switches["grant:audio"], "the app hosts Toggle as a native switch").changed(.bool(true))
        try XCTUnwrap(switches["grant:profile.read"]).changed(.bool(true))
        review.updateNow()
        XCTAssertEqual(allowed(review.runtime.value(of: "grants")),
                       ["messages.read": true, "audio": true, "profile.read": true, "clipboard": false],
                       "a native switch reports its change after its animation, outside any click, and the review keeps it")
        XCTAssertTrue(registry.records.isEmpty)
        XCTAssertEqual(review.runtime.value(of: "button"), .record(["title": .string("Plugins.Install"), "destructive": .bool(false)]))
        XCTAssertEqual(review.runtime.value(of: "accepted"), .bool(true))

        interface.currentEvent = { try? mouseUp() }
        XCTAssertTrue(review.handle("primary", directInput: true))
        let id = manifest.id
        XCTAssertEqual(registry.record(id)?.grants, ["messages.read", "audio", "profile.read"])
        XCTAssertNil(interface.interaction)

        interface.handleSettingsAction("details", args: [.string(id)])
        let state = interface.settingsState()
        guard case let .record(selected)? = state["selected"] else { return XCTFail("the details page shows the installed plugin") }
        XCTAssertEqual(allowed(selected["grants"]), ["messages.read": true, "audio": true, "profile.read": true, "clipboard": false])
        let details = LoomPluginInterface.view("plugin.details", theme: .light, state: state, size: NSSize(width: 420, height: 1400))
        details.updateNow()
        XCTAssertEqual(details.element(id: "grant:audio")?.style.value, 1)
        XCTAssertEqual(details.element(id: "grant:profile.read")?.style.value, 1)
        XCTAssertEqual(details.element(id: "grant:clipboard")?.style.value, 0)
    }

    func testConfirmationModalRefusesActionsWithoutDirectHardwareInput() throws {
        _ = NSApplication.shared
        let root = try temporaryDirectory()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store }, requireTrustedInstall: true, compile: compile)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 640), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: root.appendingPathComponent("panels.json"),
                                            theme: { .light }, compile: compile, dock: { _, _ in false })
        defer { interface.dismiss() }
        func mouseUp(pid: Int64) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        var answers: [Bool] = []
        interface.confirmAction(heading: "Uninstall Fixture?", detail: "", primary: "Uninstall") { answers.append($0) }
        let view = try XCTUnwrap(interface.interaction?.view)
        view.updateNow()
        XCTAssertNil(view.element(id: "accept"), "the confirmation is the modal's pinned button")
        XCTAssertEqual(view.runtime.document.meta["button"]?.asString, "Plugins.Confirm")
        XCTAssertEqual(view.runtime.value(of: "button"), .record(["title": .string("Uninstall"), "destructive": .bool(false)]))

        view.onEmit?("accept", [])
        view.handle("primary")
        interface.currentEvent = { nil }
        view.handle("primary", directInput: true)
        interface.currentEvent = { try? mouseUp(pid: Int64(ProcessInfo.processInfo.processIdentifier)) }
        view.handle("primary", directInput: true)
        interface.currentEvent = { try? mouseUp(pid: 0) }
        view.handle("primary", directInput: false)
        XCTAssertTrue(answers.isEmpty, "A plugin, a script or UI automation confirmed without a hardware click")
        XCTAssertNotNil(interface.interaction)

        view.handle("primary", directInput: true)
        XCTAssertEqual(answers, [true])
        XCTAssertNil(interface.interaction)
    }

    func testConfirmationRequiresExactCaseInsensitiveText() {
        let phrase = "Я понимаю риски и всё равно хочу установить плагин"
        var consent = LoomPluginReviewConsent(offered: ["clipboard"], required: [])
        XCTAssertFalse(consent.canInstall(phrase: phrase))
        consent.type(phrase + " ")
        XCTAssertFalse(consent.canInstall(phrase: phrase))
        consent.type(phrase.replacingOccurrences(of: "всё", with: "все"))
        XCTAssertFalse(consent.canInstall(phrase: phrase))
        consent.type(phrase.uppercased())
        XCTAssertTrue(consent.canInstall(phrase: phrase))
        consent.type("")
        XCTAssertFalse(consent.canInstall(phrase: phrase))
    }

    func testPackageRequiresAReasonAndRequiredFlagForEachKnownPermission() throws {
        var members = try fixture()
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(members["plugin.json"])) as? [String: Any])
        let cases: [([String: Any], String)] = [
            (["id": "store", "required": true], "store needs a non-empty reason"),
            (["id": "links:docs.example.com", "required": false, "reason": "  "], "links:docs.example.com needs a non-empty reason"),
            (["id": "network:api.example.com", "reason": "Fetch status."], "network:api.example.com must specify required"),
            (["id": "account.delete", "required": false, "reason": "Delete an account."], "Unknown permission"),
            (["id": "network", "required": false, "reason": "Fetch status."], "Unknown permission")
        ]
        for (permission, message) in cases {
            manifest["permissions"] = [permission]
            members["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest)
            XCTAssertThrowsError(try LoomPluginPackage(files: members, compile: compile)) {
                XCTAssertTrue($0.localizedDescription.contains(message), $0.localizedDescription)
            }
        }

        members = try fixture(grants: ["network:api.example.com", "network:status.example.com"])
        members["l10n/ru.json"] = Data(#"{"Permission.network:api.example.com": "Загружать прогноз.", "Permission.network:status.example.com": "Проверять состояние сервиса."}"#.utf8)
        let package = try LoomPluginPackage(files: members, compile: compile)
        XCTAssertEqual(package.permissionReasons(locale: Locale(identifier: "ru_RU")), [
            "network:api.example.com": "Загружать прогноз.",
            "network:status.example.com": "Проверять состояние сервиса."
        ])
        members["l10n/ru.json"] = Data(#"{"Permission.network:api.example.com": ""}"#.utf8)
        XCTAssertThrowsError(try LoomPluginPackage(files: members, compile: compile)) {
            XCTAssertTrue($0.localizedDescription.contains("network:api.example.com"), $0.localizedDescription)
        }
    }

    func testUndeclaredOperationsAndDestinationsAreRejectedWithoutRunningThem() throws {
        let network = """
            import network
            state unused = false
            on invoke(input) {
                if unused {
                    let value = await network.get("https://other.example.com/" + "status")
                }
            }
            Text("Fixture")
            """
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(grants: ["network:status.example.com"], source: network), compile: compile)) {
            XCTAssertTrue($0.localizedDescription.contains("other.example.com"), $0.localizedDescription)
        }
        let links = """
            import plugin
            Button("Open") {
                let allowed = await plugin.openURL("tg://resolve?domain=telegram")
            }
            """
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(grants: ["links:*"], source: links), compile: compile)) {
            XCTAssertTrue($0.localizedDescription.contains("telegram"), $0.localizedDescription)
        }
        let undeclared = """
            import telegram
            state contact = nil from telegram.contacts.list()
            Text(contact)
            """
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(source: undeclared), compile: compile)) {
            XCTAssertTrue($0.localizedDescription.contains("contacts.read"), $0.localizedDescription)
        }
    }

    func testRequiredGrantsGateRegistryInstallAndDisablingIsPersisted() throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let root = try temporaryDirectory()
        let registry = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        let package = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard"], required: ["messages.read"]), compile: compile)
        let id = package.manifest.id
        let plan = try registry.prepare(package)
        XCTAssertThrowsError(try registry.install(plan, consent: ["clipboard"]))
        XCTAssertTrue(registry.records.isEmpty)
        try registry.install(plan, consent: ["messages.read"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        try runtime.grantFromSettings("clipboard", record: XCTUnwrap(registry.record(id)))
        XCTAssertTrue(session.allows("clipboard"))
        try registry.revoke("clipboard", plugin: id)
        XCTAssertEqual(registry.record(id)?.enabled, true)
        try registry.revoke("messages.read", plugin: id)
        XCTAssertFalse(session.active)
        XCTAssertEqual(registry.record(id)?.enabled, false)
        XCTAssertThrowsError(try registry.setEnabled(true, plugin: id))
        let restarted = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        XCTAssertEqual(restarted.record(id)?.enabled, false)
        XCTAssertEqual(restarted.record(id)?.grants, [])
        try runtime.grantFromSettings("messages.read", record: XCTUnwrap(registry.record(id)))
        XCTAssertEqual(registry.record(id)?.enabled, false)
        try registry.setEnabled(true, plugin: id)
        XCTAssertEqual(registry.record(id)?.enabled, true)
    }

    private func review(_ package: LoomPluginPackage) throws -> LoomPluginReview {
        var result: LoomPluginReview?
        let finished = expectation(description: "Mock review finished")
        LoomPluginReview.analyze(package) {
            result = $0
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
        return try XCTUnwrap(result)
    }

    func testInstalledLegacyManifestKeepsItsExistingGrants() throws {
        let root = try temporaryDirectory()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        var files = try fixture(grants: ["network:status.example.com"])
        let manifestData = try XCTUnwrap(files["plugin.json"])
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        manifest["permissions"] = [["id": "network", "reason": "Check service status."]]
        manifest["networkAllowlist"] = ["status.example.com"]
        files["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest)
        XCTAssertThrowsError(try LoomPluginPackage(files: files, compile: compile))

        let digest = LoomPluginPackage.hash(files)
        let id = try XCTUnwrap(manifest["id"] as? String)
        let index = ["records": [id: ["manifest": manifest, "digest": digest,
                                      "enabled": true, "grants": ["network:status.example.com"]]], "removeData": []] as [String: Any]
        try JSONSerialization.data(withJSONObject: index).write(to: root.appendingPathComponent("index.json"))
        try PropertyListEncoder().encode(["files": files]).write(to: root.appendingPathComponent("\(id)-\(digest).package"))

        let registry = try LoomPluginRegistry(root: root, store: { store }, requireTrustedInstall: true, compile: compile)
        let deadline = Date(timeIntervalSinceNow: 3)
        while registry.activeRecords.isEmpty, registry.record(id)?.enabled == true, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(registry.activeRecords.first?.digest, digest)
        XCTAssertEqual(registry.record(id)?.grants, ["network:status.example.com"])
        XCTAssertEqual(registry.record(id)?.manifest.requiredGrants, [])
    }

    private func fixture(id: String = "org.example.install-review", version: String = "1.0.0", grants: [String] = [], point: LoomPluginPoint = .settings,
                         source: String = "Text(\"Fixture\")", required: Set<String> = []) throws -> [String: Data] {
        let manifest: [String: Any] = [
            "format": 1, "id": id, "name": "Fixture", "author": "Test",
            "version": version, "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "extensions": [["id": "main", "point": point.rawValue, "document": "main", "title": "Fixture"]],
            "permissions": grants.map { ["id": $0, "required": required.contains($0), "reason": "Fixture permission"] }
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]),
                "documents/main.loom": Data(source.utf8)]
    }
}

final class PluginConfirmationFieldTests: XCTestCase {
    private final class TextDrag: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingDestinationWindow: NSWindow? = nil
        let draggingSourceOperationMask: NSDragOperation = .copy
        let draggingLocation: NSPoint = .zero
        let draggedImageLocation: NSPoint = .zero
        let draggedImage: NSImage? = nil
        let draggingSource: Any? = nil
        let draggingSequenceNumber = 0
        var draggingFormation: NSDraggingFormation = .none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        let springLoadingHighlight: NSSpringLoadingHighlight = .none

        init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    }

    func testPasteActionsServicesAndTextDropCannotFillConfirmation() throws {
        _ = NSApplication.shared
        let phrase = "I understand the risks and want to install this plugin anyway"
        var consent = LoomPluginReviewConsent(offered: [], required: [])
        let control = LoomPluginConfirmationControl(label: "Type confirmation") { consent.type($0) }
        let field = control.field
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(phrase, forType: .string)
        let shortcut = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                     timestamp: 0, windowNumber: 0, context: nil, characters: "v",
                                                     charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        XCTAssertTrue(field.performKeyEquivalent(with: shortcut))
        XCTAssertFalse(field.validateUserInterfaceItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")))
        field.paste(nil)
        field.pasteAsPlainText(nil)
        field.pasteAsRichText(nil)
        XCTAssertFalse(field.readSelection(from: pasteboard))
        XCTAssertFalse(field.readSelection(from: pasteboard, type: .string))
        XCTAssertNil(field.validRequestor(forSendType: nil, returnType: .string))
        let drag = TextDrag(pasteboard)
        XCTAssertEqual(field.draggingEntered(drag), [])
        XCTAssertEqual(field.draggingUpdated(drag), [])
        XCTAssertFalse(field.prepareForDragOperation(drag))
        XCTAssertFalse(field.performDragOperation(drag))
        XCTAssertEqual(field.string, "")
        XCTAssertFalse(consent.canInstall(phrase: phrase))
        for character in phrase {
            field.insertText(String(character), replacementRange: field.selectedRange())
        }
        XCTAssertEqual(field.string, phrase)
        XCTAssertTrue(consent.canInstall(phrase: phrase))
        field.setSelectedRange(NSRange(location: 0, length: phrase.utf16.count))
        XCTAssertFalse(field.writeSelection(to: pasteboard, type: .string))
    }
}
