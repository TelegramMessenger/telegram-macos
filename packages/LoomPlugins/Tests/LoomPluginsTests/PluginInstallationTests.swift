#if canImport(AppKit)
import AppKit
import LoomAssetHelper
import LoomAssetWire
import LoomCMSHelperServer
import LoomCMSVerifierServer
import Security
#endif
import Foundation
import ContentDigest
import LoomCompiler
import LoomCompilerXPC
import PlatformServices
import LoomStore
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(AssistantStudio) @_spi(LoomPluginTools) @testable import LoomPlugins
@_spi(LoomPluginTools) @testable import LoomPluginsCore

@available(macOS 10.15, *)
final class PluginInstallationTests: PluginArchiveTestCase {
    private let compile: LoomPluginPackage.Compile = { source, id, modules in
        try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
    }

    private func signed(_ files: [String: Data], key: Ed25519.SigningKey,
                        id: String = LoomPluginInstallTrust.publisherKeyID) throws -> [String: Data] {
        var contents = files
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        contents["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: id, signature: key.signature(for: digest)))
        return contents
    }

    func testRepositorySearchLinkAndInstallUseVerifiedIndexAndArchive() throws {
        let folder = fixtures.appendingPathComponent("ReviewNetwork")
        let files = try LoomPluginPackage.readFiles(folder)
        let manifest = try LoomPluginPackage(files: files, compile: compile).manifest
        let entry = LoomPluginRepository.Entry(id: manifest.id, name: manifest.name, author: manifest.author,
                                               version: manifest.version, digest: LoomPluginPackage.hash(files))
        let payload = try JSONEncoder().encode(LoomPluginRepository.Index(format: 1, entries: [entry]))
        let publisher = Ed25519.SigningKey()
        let unrelated = Ed25519.SigningKey()
        let trust = LoomPluginInstallTrust(publisherKey: publisher.publicKey)
        XCTAssertNil(LoomPluginInstallTrust(publisherKey: publisher.publicKey.dropLast()).official)
        let base = URL(string: "https://plugins.example.com/releases")!
        let root = try pluginTestDirectory()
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
        func writeIndex(_ data: Data, signedBy key: Ed25519.SigningKey, signedPayload: Data? = nil) throws {
            let input = LoomPluginRepository.indexSignatureInput(signedPayload ?? data)
            let signature = LoomPluginSignature(keyID: LoomPluginInstallTrust.publisherKeyID, signature: key.signature(for: input))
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
        let registry = try LoomPluginRegistry(pluginTestRoot: root.appendingPathComponent("installed"),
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
        var changed = files
        changed["documents/main.loom"]?.append(Data("\n".utf8))
        try LoomPluginArchive.make(signed(changed, key: publisher)).write(to: archive)
        XCTAssertThrowsError(try download())
    }

    func testADevelopmentFolderInstallsUnsignedWhereSignedPackagesAreRequired() throws {
        let root = try pluginTestDirectory()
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
        let root = try pluginTestDirectory()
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

    #if canImport(AppKit)
    private func runOpenSSL(_ args: [String], in folder: URL) throws {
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

    func testLocalArchivesAndDeveloperCMSVerificationUsePinnedKeys() throws {
        let files = try fixture()
        let publisher = Ed25519.SigningKey()
        let rogue = Ed25519.SigningKey()
        let folder = try pluginTestDirectory()
        let digest = try XCTUnwrap(LoomPluginArchive.digestBytes(LoomPluginPackage.hash(files)))
        try digest.write(to: folder.appendingPathComponent("digest"))

        func sign(_ name: String, _ extra: [String] = []) throws -> Data {
            try runOpenSSL(["cms", "-sign", "-binary", "-nodetach", "-md", "sha256", "-in", "digest", "-signer", name + ".pem",
                            "-inkey", name + ".key", "-outform", "DER", "-out", name + ".cms"] + extra, in: folder)
            return try Data(contentsOf: folder.appendingPathComponent(name + ".cms"))
        }
        func certificate(_ name: String) throws -> Data {
            try runOpenSSL(["x509", "-in", name + ".pem", "-outform", "DER", "-out", name + ".der"], in: folder)
            return try Data(contentsOf: folder.appendingPathComponent(name + ".der"))
        }
        try runOpenSSL(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=App/OU=SAME_TEAM", "-keyout", "app.key", "-out", "app.pem"], in: folder)
        try runOpenSSL(["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=Other/OU=SAME_TEAM", "-keyout", "other.key", "-out", "other.pem"], in: folder)
        try runOpenSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", "ec.key"], in: folder)
        try runOpenSSL(["req", "-x509", "-new", "-key", "ec.key", "-days", "1", "-subj", "/CN=EC", "-out", "ec.pem"], in: folder)

        let appCertificate = try certificate("app"), ecCertificate = try certificate("ec")
        let goodSignature = try sign("app")
        let otherSignature = try sign("other")
        let verifier = HeadlessIsolatedHelpers.service(.cmsVerifier, work: LoomCMSHelperService.answer)
        let trust = LoomPluginInstallTrust(official: LoomPluginPackage.ed25519(keys: [LoomPluginInstallTrust.publisherKeyID: publisher.publicKey]), developer: { signature, signedDigest in
            guard let request = LoomCMSRequest(signature: signature.signature, digest: signedDigest, certificate: appCertificate),
                  let record = verifier.signerRecord(request),
                  LoomPluginDeveloperVerifier.accepts(record, digest: signedDigest, certificate: appCertificate) else {
                throw LoomPluginInstallFailure.localSignature
            }
            return "developer:fixture"
        }, publisherSigner: nil)
        func local(_ files: [String: Data]) throws -> LoomPluginPackage { try trust.local(LoomPluginArchive.make(files), compile: compile) }
        func withCMS(_ signature: Data) throws -> [String: Data] {
            files.merging(["signature.json": try JSONEncoder().encode(LoomPluginSignature(keyID: LoomPluginInstallTrust.developerKeyID, signature: signature))]) { $1 }
        }
        XCTAssertNoThrow(try local(signed(files, key: publisher)))
        XCTAssertEqual(try local(withCMS(goodSignature)).signer, "developer:fixture")
        XCTAssertThrowsError(try local(withCMS(otherSignature)))
        XCTAssertThrowsError(try local(signed(files, key: rogue)))
        XCTAssertThrowsError(try local(files))
        XCTAssertFalse(LoomCMSSignature.verify(goodSignature, digest: Data(repeating: 2, count: 32), certificate: appCertificate))
        var tampered = try withCMS(goodSignature)
        tampered["documents/main.loom"]?.append(Data("\n".utf8))
        XCTAssertThrowsError(try local(tampered))

        for (name, extra, pinned) in [("app", [String](), appCertificate), ("app", ["-noattr"], appCertificate), ("app", ["-stream"], appCertificate), ("ec", [], ecCertificate)] {
            let signature = try sign(name, extra)
            let record = try XCTUnwrap(LoomCMSSignerExtractor.record(signature).flatMap { LoomCMSSignerRecord.decode($0.encoded) }, "\(name) \(extra)")
            XCTAssertEqual(record.signedAttributes == nil, extra == ["-noattr"])
            XCTAssertTrue(LoomPluginDeveloperVerifier.accepts(record, digest: digest, certificate: pinned), "\(name) \(extra)")
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(record, digest: Data(repeating: 7, count: 32), certificate: pinned))
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(record, digest: digest, certificate: pinned == appCertificate ? ecCertificate : appCertificate))
            var flipped = record.signature
            flipped[flipped.count / 2] ^= 1
            XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(try XCTUnwrap(LoomCMSSignerRecord(algorithm: record.algorithm, signature: flipped, signedAttributes: record.signedAttributes)), digest: digest, certificate: pinned))
            if record.signedAttributes != nil {
                XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(try XCTUnwrap(LoomCMSSignerRecord(algorithm: record.algorithm, signature: record.signature, signedAttributes: nil)), digest: digest, certificate: pinned))
                XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(LoomCMSSignerRecord(algorithm: record.algorithm, signature: record.signature, signedAttributes: Data([0x31, 0x00]))!, digest: digest, certificate: pinned))
            }
        }
        XCTAssertFalse(LoomPluginDeveloperVerifier.accepts(try XCTUnwrap(LoomCMSSignerExtractor.record(otherSignature)), digest: digest, certificate: appCertificate))
    }
    #endif

    func testStaticAndMockSimulationIdentifyRiskCombinations() throws {
        let benign = try review(LoomPluginPackage(files: fixture(), compile: compile))
        XCTAssertEqual(benign.assessment(for: []).severity, .low)
        XCTAssertTrue(benign.observed.isEmpty)
        let network = try LoomPluginPackage(files: LoomPluginPackage.readFiles(fixtures.appendingPathComponent("ReviewNetwork")), compile: compile)
        let critical = try review(network)
        let assessment = critical.assessment(for: network.manifest.requestedGrants)
        XCTAssertEqual(critical.assessment(for: network.manifest.requiredGrants).severity, .moderate)
        XCTAssertEqual(assessment.severity, .critical)
        XCTAssertEqual(assessment.findings.first?.key, "MessagesNetwork")
        XCTAssertEqual(critical.targets, ["status.example.com"])
        XCTAssertTrue(critical.observed.isSuperset(of: ["telegram.messages.get", "network.get"]))

        let clipboard = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard", "contacts.read"], source: "import telegram\nimport plugin\nstate m = nil from telegram.messages.get(id: \"message:2:42:0:7\")\nButton(\"C\") { plugin.copyText(m.text) }"), compile: compile)
        let high = try review(clipboard)
        XCTAssertEqual(high.assessment(for: clipboard.manifest.requestedGrants).severity, .high)
        XCTAssertEqual(high.unused, ["contacts.read"])
        XCTAssertEqual(high.assessment(for: clipboard.manifest.requestedGrants).findings.map(\.key), ["ReadClipboard", "Unused"])
        XCTAssertEqual(high.assessment(for: clipboard.manifest.requestedGrants.union(["links:docs.example.com", "network:status.example.com"])).findings.map(\.key),
                       ["MessagesContactsNetwork", "ReadClipboard", "ReadLinks", "Unused"])

        let event = try LoomPluginPackage(files: fixture(grants: ["messages.read", "messages.write"], point: .newMessage, source: "import telegram\nstate context = [:]\non invoke(i) { let r = await telegram.write.sendText(i.peerId, \"F\") }\nText(\"F\")"), compile: compile)
        let background = try review(event)
        XCTAssertEqual(background.assessment(for: event.manifest.requestedGrants).severity, .high)
        XCTAssertTrue(background.assessment(for: event.manifest.requestedGrants).findings.contains { $0.key == "WriteEvents" })
        XCTAssertTrue(background.observed.contains("telegram.write.sendText"))
    }

    func testSignedUpdateReviewsAllGrantsAndRejectsStaleApproval() throws {
        let key = Ed25519.SigningKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey)
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(), verifier: trust.verifier,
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
        let source = "import plugin\nButton(\"Open\") { let r = await plugin.openURL(\"https://docs.example.com/guide\") }"
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(source: source), compile: compile))
        let package = try LoomPluginPackage(files: fixture(grants: ["links:docs.example.com", "links:telegram"], source: source), compile: compile)
        let grants = package.manifest.requestedGrants
        XCTAssertEqual(grants, ["links:docs.example.com", "links:telegram"])
        XCTAssertNoThrow(try LoomPluginPackage(files: fixture(grants: ["links:telegram"], source: "import plugin\nButton(\"O\") { let _ = await plugin.openURL(\"https://t.me/durov\") }"), compile: compile))
        XCTAssertThrowsError(try LoomPluginPackage(files: fixture(source: "import plugin\nButton(\"C\") { plugin.copyText(\"F\") }"), compile: compile))
    }

    func testInstallSheetGatesRequiredGrantsAndReassessesTheOptionalSelection() throws {
        startPluginTestApplication()
        let folder = try pluginTestDirectory()
        let fixture = try LoomPluginPackage.readFiles(fixtures.appendingPathComponent("ReviewNetwork"))
        let key = Ed25519.SigningKey()
        let trust = LoomPluginInstallTrust(publisherKey: key.publicKey)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: folder.appendingPathComponent("registry"), store: { store },
                                              verifier: trust.verifier, requireTrustedInstall: true, compile: compile)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let phrase = "I understand the risks and want to install this plugin anyway"
        let interface = try pluginTestInterface(runtime, directoryPrefix: "loom-plugin-install-", compile: compile, trust: trust, localize: { $0 == "Plugins.ConfirmationPhrase" ? phrase : $0 }).interface
        func sheet(for package: LoomPluginPackage, in reg: LoomPluginRegistry) throws -> (any LoomPageView, LoomPluginInterface.ReviewSheet) {
            let presentation = interface.makeReviewSheet(try reg.prepare(package, replaceGrants: true), review: try review(package), attribution: nil)
            let view = LoomPluginInterface.view("plugin.install", theme: .light, state: presentation.state, size: CGSize(width: 440, height: 1200), media: presentation.media)
            presentation.attach(view)
            view.onEmit = { _ = presentation.update($0, $1) }
            view.dispatch("appear"); view.updateNow()
            return (view, presentation)
        }
        func tap(_ view: any LoomPageView, _ id: String) throws { XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(withId: id)))); view.updateNow() }

        let (official, officialPres) = try sheet(for: try LoomPluginPackage(files: signed(fixture, key: key), verifier: trust.verifier, compile: compile), in: registry)
        defer { official.onEmit = nil }
        try tap(official, "grant:network:status.example.com")
        XCTAssertNil(official.element(withId: "phraseHint"))
        XCTAssertEqual(officialPres.acceptedGrants(), ["messages.read", "network:status.example.com"])

        var unsignedFiles = fixture; unsignedFiles["signature.json"] = nil
        let unsignedReg = try LoomPluginRegistry(root: folder.appendingPathComponent("unsigned"), store: { store }, requireTrustedInstall: false, compile: compile)
        let (view, presentation) = try sheet(for: try LoomPluginPackage(files: unsignedFiles, verifier: nil, compile: compile), in: unsignedReg)
        defer { view.onEmit = nil }
        try tap(view, "grant:messages.read")
        XCTAssertNil(presentation.acceptedGrants())
        try tap(view, "grant:messages.read")
        try tap(view, "grant:network:status.example.com")
        XCTAssertEqual(view.runtime.value(of: "accepted"), .bool(false))
        XCTAssertFalse(try XCTUnwrap(view.element(withId: "phraseHint")).style.selectable)
        try tap(view, "grant:network:status.example.com")
        XCTAssertEqual(presentation.acceptedGrants(), ["messages.read"])
    }

    #if canImport(AppKit)
    @available(macOS 14.0, *)
    func testAskingSheetsOnADirectPageNeedDirectInputAndClosingMeansNo() throws {
        let runtime = LoomPluginRuntime(registry: try pluginTestRegistry(directoryPrefix: "loom-plugin-sheets-"), backend: { nil }, isPeerVisible: { _ in true })
        let (interface, window) = try pluginTestInterface(runtime, directoryPrefix: "loom-plugin-sheets-", size: CGSize(width: 440, height: 600))
        var page: LoomApplicationPage?, close: (() -> Void)?
        interface.presentModal = { request, event, closed in
            let document = LoomPluginInterface.view(request.id, theme: .light, state: request.state).runtime.document
            let shown = LoomApplicationPage(id: request.id, document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: window.frame, trust: .app)
            (page, close, shown.onEvent) = (shown, closed, event)
            window.contentView = shown.platformView
            return LoomPluginModalPresentation(view: shown.platformView) {}
        }
        interface.currentEvent = { PluginTestEvent(.mouseUp, isFromHardware: true) }
        for (id, asks, answer) in [("consent", true, "accept"), ("install", true, "accept"), ("copyUpdate", true, "switch"), ("writeConfirm", true, "confirm"), ("url", false, "file")] {
            var answers: [String] = []
            for closing in [false, true] {
                interface.presentDocument("plugin." + id, state: [:], requiresDirectInput: asks) { action, _ in answers.append(action) }
                let shown = try XCTUnwrap(page)
                XCTAssertTrue(shown.page != nil && shown.platformView != nil)
                if asks && !closing { shown.onEvent?(answer, []); shown.handle("primary") }
                XCTAssertEqual(answers, closing ? [answer] : [], id)
                if closing { close?() } else { shown.handle("primary", directInput: true) }
            }
            XCTAssertEqual(answers, [answer, "cancel"], id)
        }
    }

    @available(macOS 14.0, *)
    func testASheetGrowsFromTheRowPressedOnADirectPage() throws {
        let document = try LoomCompiler.compile("Rect().fill(.accent).frame(width: 200, height: 160).id(\"row\").onTap { emit(\"open\") }")
        let page = LoomApplicationPage(id: "row", document: document, context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: CGRect(x: 0, y: 0, width: 200, height: 160), trust: .app)
        let view = try XCTUnwrap(page.platformView), window = pluginTestWindow(view.frame)
        defer { page.page?.close(); window.close() }
        window.contentView = view
        var source: LoomPlatformView?
        page.onEvent = { _, _ in source = LoomPluginInterface.morphSource(of: view)?() as? LoomPlatformView }
        page.startSources()
        view.updateNow()
        for (type, press) in [(NSEvent.EventType.leftMouseDown, view.mouseDown), (.leftMouseUp, view.mouseUp)] {
            press(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: 100, y: 80), to: nil), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        XCTAssertEqual(source?.frame, view.bounds)
        XCTAssertNil(LoomPluginInterface.morphSource(of: view))
    }

    func testConfirmationModalRefusesActionsWithoutDirectHardwareInput() throws {
        _ = NSApplication.shared
        let root = try pluginTestDirectory()
        let registry = try LoomPluginRegistry(pluginTestRoot: root, requireTrustedInstall: true, compile: compile)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let interface = try pluginTestInterface(runtime, directoryPrefix: "loom-plugin-confirm-", compile: compile).interface
        func mouseUp(pid: Int64) throws -> NSEvent {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            return try XCTUnwrap(NSEvent(cgEvent: event))
        }
        var answers: [Bool] = []
        interface.openPluginTestModals()
        interface.confirmAction(heading: "Uninstall Fixture?", detail: "", primary: "Uninstall") { answers.append($0) }
        let view = try XCTUnwrap(interface.interaction?.view as? any LoomPageView)
        view.dispatch("appear"); view.updateNow()
        XCTAssertNil(view.element(withId: "accept"), "the confirmation is the modal's pinned button")
        XCTAssertEqual(view.runtime.document.meta["button"]?.asString, "Plugins.Confirm")
        XCTAssertEqual(view.runtime.value(of: "button"), .record(["title": .string("Uninstall"), "destructive": .bool(false)]))

        view.onEmit?("accept", [])
        view.dispatch("primary")
        interface.currentEvent = { nil }
        view.dispatch("primary", directInput: true)
        interface.currentEvent = { try? mouseUp(pid: Int64(ProcessInfo.processInfo.processIdentifier)) }
        view.dispatch("primary", directInput: true)
        interface.currentEvent = { try? mouseUp(pid: 0) }
        view.dispatch("primary", directInput: false)
        XCTAssertTrue(answers.isEmpty, "A plugin, a script or UI automation confirmed without a hardware click")
        XCTAssertNotNil(interface.interaction)

        view.dispatch("primary", directInput: true)
        XCTAssertEqual(answers, [true])
        XCTAssertNil(interface.interaction)
    }
    #endif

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
        let cases: [([String], String, String)] = [
            (["network:status.example.com"], "import network\nstate u = false\non invoke(i) { if u { let v = await network.get(\"https://other.example.com/\" + \"s\") } }\nText(\"x\")", "other.example.com"),
            (["links:*"], "import plugin\nButton(\"O\") { let a = await plugin.openURL(\"tg://resolve?domain=telegram\") }", "telegram"),
            ([], "import telegram\nstate c = nil from telegram.contacts.list()\nText(c)", "contacts.read")
        ]
        for (grants, source, expected) in cases {
            XCTAssertThrowsError(try LoomPluginPackage(files: fixture(grants: grants, source: source), compile: compile)) {
                XCTAssertTrue($0.localizedDescription.contains(expected), $0.localizedDescription)
            }
        }
    }

    func testRequiredGrantsGateRegistryInstallAndDisablingIsPersisted() throws {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let root = try pluginTestDirectory()
        let registry = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        let package = try LoomPluginPackage(files: fixture(grants: ["messages.read", "clipboard"], required: ["messages.read"]), compile: compile)
        let id = package.manifest.id
        let plan = try registry.prepare(package)
        XCTAssertThrowsError(try registry.install(plan, consent: ["clipboard"]))
        XCTAssertTrue(registry.records.isEmpty)
        try registry.install(plan, consent: ["messages.read"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let session = try runtime.open(.settings)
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
        let root = try pluginTestDirectory()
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
        try pluginFixtureFiles(id: id, name: "Fixture", source: source, version: version, author: "Test",
                               permissions: grants.map { ["id": $0, "required": required.contains($0), "reason": "Fixture permission"] },
                               entries: [["id": "main", "point": point.rawValue, "document": "main", "title": "Fixture"]])
    }
}

#if canImport(AppKit)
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
        let control = try XCTUnwrap(LoomPluginConfirmationControl(label: "Type confirmation") { consent.type($0) })
        let field = try XCTUnwrap(control.field.host as? NSTextView)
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
#endif
