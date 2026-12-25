import Foundation
import XCTest
import LoomCompiler
import LoomCompilerServer
@testable import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTools
import LoomUI
import PlatformServices

private final class PatientCompilerService: IsolatedService {
    static let patience: TimeInterval = 60
    private let service: IsolatedService

    init(_ service: IsolatedService) { self.service = service }

    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        service.submit(operation, message: message, timeout: Self.patience, priority: priority, progress: progress, completion: completion)
    }

    func lease(onLoss: @escaping () -> Void) -> IsolatedLease { service.lease(onLoss: onLoss) }
    func endIfIdle() { service.endIfIdle() }
}

final class LoomCompilerXPCTests: XCTestCase {
    static func makeClient() -> LoomCompilerClient {
        let service = HeadlessIsolatedHelpers.service(.loomCompile(timeLimit: PatientCompilerService.patience)) { request, _ in LoomCompileService.answer(request) }
        return LoomCompilerClient { PatientCompilerService(service) }
    }

    let client: LoomCompilerClient = LoomCompilerXPCTests.makeClient()

    #if !APP_STORE
    func testDeveloperRequestCrossesTheServiceWithValidatedFields() {
        let parsed = expectation(description: "parsed")
        let valid = #"{"v":1,"id":"42","method":"read_file","token":"example","params":{"project":"demo","path":"plugin.json"}}"#
        client.parseDeveloperRequest(Data(valid.utf8)) { id, method, token, params in
            XCTAssertEqual(id, "42")
            XCTAssertEqual(method, "read_file")
            XCTAssertEqual(token, "example")
            XCTAssertEqual(params, ["project": "demo", "path": "plugin.json"])
            parsed.fulfill()
        }
        let refused = expectation(description: "unsupported version")
        client.parseDeveloperRequest(Data(valid.replacingOccurrences(of: #""v":1"#, with: #""v":2"#).utf8)) { id, method, token, params in
            XCTAssertNil(id)
            XCTAssertNil(method)
            XCTAssertNil(token)
            XCTAssertNil(params)
            refused.fulfill()
        }
        wait(for: [parsed, refused], timeout: 5)
    }
    #endif

    @MainActor
    func testUserSourceRejectsExternalBytecodeAndRunsWithRestrictedTrust() throws {
        let source = "Text(\"Loom\")"
        let binary = try LoomCompiler.compile(source).encoded()
        XCTAssertThrowsError(try client.loadUserSource(binary, fileName: "test.loomb"))
        XCTAssertThrowsError(try client.loadUserSource(binary, fileName: "test.loom"))
        XCTAssertThrowsError(try client.loadUserSource(Data("import account\nButton(\"Log out\") { account.logout() }".utf8), fileName: "test.loom"))
        let loaded = try client.loadUserSource(Data(source.utf8), fileName: "test.loom")
        let scope = LoomDocumentScope()
        let runtime = try loaded.makeRuntime(in: scope)
        XCTAssertEqual(runtime.trust, .user)
    }

    func testCompilesInTheHelperWithSourceMapsAndTheSameBytes() throws {
        let source = "import format\nstate n = 1536\nVStack {\n    Text(format.bytes(n))\n    Button(\"a\") { n += 1 }\n}"
        let (doc, map) = try client.compile(source, prelude: nil, trust: .untrusted)
        let local = try LoomCompiler.compileWithSourceMap(source, libraries: LoomTelegramLibraries.registry(), trust: .untrusted)
        XCTAssertEqual(doc.encoded(), local.document.encoded())
        XCTAssertEqual(map, local.sourceMap)
        XCTAssertEqual(try client.compileEncoded(source, prelude: nil, trust: .untrusted), local.document.encoded(), "the encoded reply is the compiled document, not decoded in the app")
    }

    #if !APP_STORE
    func testDeveloperDiagnosticsKeepTheImportedFileAndPosition() throws {
        let main = "documents/main.loom"
        let module = "documents/parts.loom"
        let source = "import \"./parts.loom\"\nstate items = []\nVStack { Tile(items: items) }"
        func check(_ body: String) throws -> [LoomCompileDiagnostic] {
            try client.diagnoseDeveloperPlugin(source, sourceID: main) { _, _ in LoomModuleSource(id: module, text: body) }
        }
        let warning = try XCTUnwrap(try check("component Tile(items) {\n\n\nfor row in items { Text(row) }\n}").first)
        XCTAssertEqual(warning.isError, false)
        XCTAssertEqual(warning.file, module)
        XCTAssertEqual(warning.line, 4)
        XCTAssertGreaterThan(warning.column, 0)
        let errors = try client.diagnoseDeveloperPlugin("VStack {\nMissingComponent()\n}", sourceID: main) { _, _ in
            throw LoomCompilation.Failure(message: "Unexpected import")
        }
        let error = try XCTUnwrap(errors.last)
        XCTAssertEqual(error.isError, true)
        XCTAssertEqual(error.file, main)
        XCTAssertEqual(error.line, 2)
        XCTAssertGreaterThan(error.column, 0)
    }
    #endif

    func testPluginCompilerUsesTheRestrictedRegistryAndInMemoryModules() throws {
        let source = """
        import parts from "./parts.loom"
        import store
        import telegram
        state contacts = nil from telegram.contacts.list()
        on save() { store.set("name", "Ada") }
        parts.Tile()
        """
        let resolver: LoomModuleResolver = { path, importer in
            XCTAssertEqual(path, "./parts.loom")
            XCTAssertEqual(importer, "documents/main.loom")
            return LoomModuleSource(id: "documents/parts.loom", text: "component Tile { Text(\"Notes\") }")
        }
        let document = try client.compilePlugin(source, sourceID: "documents/main.loom", modules: resolver)
        XCTAssertTrue(document.functions.contains("telegram.contacts.list"))
        XCTAssertTrue(document.functions.contains("store.set"))
        XCTAssertThrowsError(try client.compilePlugin("import ui; Text(ui.title())", sourceID: "documents/main.loom", modules: resolver))
    }

    #if DEBUG
    func testDebugMenuCompilesWithCheckoutPrelude() throws {
        let prelude = LoomPrelude.telegram
        let menu = "Menu(items: [])"
        _ = try client.compile(menu, prelude: prelude, trust: .app)
    }
    #endif

    func testPreparedPreludeChangesKeepTheDocumentAndSourceMapInSync() throws {
        let source = "Card().id(\"card\")"
        for label in ["one", "one", "two", "one"] {
            let prelude = "component Card { Text(\"\(label)\") }"
            let expected = try LoomCompiler.compileWithSourceMap(source, prelude: prelude, trust: .app)
            let output = try client.compile(source, prelude: prelude, trust: .app)
            XCTAssertEqual(output.document.encoded(), expected.document.encoded())
            XCTAssertEqual(output.sourceMap, expected.sourceMap)
        }
    }

    func testPluginCompilerSupportsRound3EventsPowerQueriesAndConfirmedWrites() throws {
        let source = """
        import telegram
        state peerId = "peer:0:42"
        state ev = nil from telegram.events.onNewMessage("mentions")
        state stats = nil from telegram.analytics.messageStats(peerId, 7, 500, 10)
        state status = ""
        on sendReply() {
            let res = await telegram.write.sendText(peerId, "Hello")
            status = res.status
        }
        Text(status)
        """
        let resolver: LoomModuleResolver = { _, _ in
            throw LoomCompilation.Failure(message: "no modules")
        }
        let document = try client.compilePlugin(source, sourceID: "documents/main.loom", modules: resolver)
        XCTAssertTrue(document.functions.contains("telegram.events.onNewMessage"))
        XCTAssertTrue(document.functions.contains("telegram.analytics.messageStats"))
        XCTAssertTrue(document.functions.contains("telegram.write.sendText"))
        XCTAssertThrowsError(try client.compile(source, prelude: nil, trust: .untrusted, includeTelegramReads: true))
    }

    func testModuleImportsUseTheHostResolver() throws {
        let source = """
        import parts from "./parts.loom"
        parts.Tile()
        """
        let main = "/test/main.loom"
        let resolver: LoomModuleResolver = { path, importer in
            switch (path, importer) {
            case ("./parts.loom", main):
                return LoomModuleSource(id: "/test/parts.loom", text: "import \"./detail.loom\"; component Tile { Text(caption) }")
            case ("./detail.loom", "/test/parts.loom"):
                return LoomModuleSource(id: "/test/detail.loom", text: "let caption = \"Linked\"")
            default:
                throw LoomCompilation.Failure(message: "unexpected module request")
            }
        }
        let (doc, map) = try client.compile(source, prelude: nil, trust: .user, modules: resolver, sourceID: main)
        let local = try LoomCompiler.compileWithSourceMap(source, libraries: LoomTelegramLibraries.registry(), trust: .user, modules: resolver, sourceID: main)
        XCTAssertEqual(doc.encoded(), local.document.encoded())
        XCTAssertEqual(map, local.sourceMap)
        XCTAssertThrowsError(try client.compile(source, prelude: nil, trust: .user, modules: { _, _ in
            throw LoomCompilation.Failure(message: "module signature rejected")
        }, sourceID: main)) { error in
            XCTAssertTrue((error as? LoomCompilation.Failure)?.message.contains("module signature rejected") == true)
        }
    }

    func testTheHelperRegistersTelegramHostModules() throws {
        XCTAssertNoThrow(try client.compile("import dates from \"telegram:dates\"\nText(dates.pad2(7))", prelude: nil, trust: .app))
    }

    func testErrorsTrustAndLimitsComeBackAsFailures() {
        func failure(_ source: String, trust: LoomTrust = .app) -> LoomCompilation.Failure? {
            do { _ = try client.compile(source, prelude: nil, trust: trust); return nil } catch { return error as? LoomCompilation.Failure }
        }
        let f = failure("VStack {\n  Foo()\n}")
        XCTAssertEqual(f?.line, 2)
        XCTAssertTrue(f?.message.contains("unknown view Foo") ?? false)
        XCTAssertTrue(failure("import account\nButton(\"x\") { account.logout() }", trust: .user)?.message.contains("needs app access") ?? false)
        XCTAssertTrue(failure(String(repeating: "x", count: LoomCompilerXPCInterface.maximumSourceBytes + 1))?.message.contains("larger than") ?? false)
        XCTAssertNotNil(failure(String(repeating: "VStack { ", count: 50_000)))
    }

    func testAppCompilesDecodeWithTheBundledDepthLimit() throws {
        let depth = 80
        let source = String(repeating: "VStack {\n", count: depth) + "Text(\"deep\")\n" + String(repeating: "}\n", count: depth)
        let local = try LoomCompiler.compile(source, libraries: LoomTelegramLibraries.registry(), trust: .app)
        XCTAssertThrowsError(try Document(data: local.encoded()))
        XCTAssertNoThrow(try Document(data: local.encoded(), limits: .bundled))
        let (doc, _) = try client.compile(source, prelude: nil, trust: .app)
        XCTAssertEqual(doc.encoded(), local.encoded())
        XCTAssertThrowsError(try client.compile(source, prelude: nil, trust: .untrusted))
    }

    func testWarningsComeBackWithTheDocument() throws {
        LoomCompilation.lastWarnings = []
        _ = try client.compile("VStack {\n    Text(\"a\").frame(height: 20).padding(bottom: 4)\n}", prelude: nil, trust: .app)
        XCTAssertEqual(LoomCompilation.lastWarnings.count, 1)
        XCTAssertEqual(LoomCompilation.lastWarnings.first?.line, 2)
        XCTAssertTrue(LoomCompilation.lastWarnings.first?.message.contains("margin") ?? false)
        _ = try client.compile("Text(\"a\")", prelude: nil, trust: .app)
        XCTAssertTrue(LoomCompilation.lastWarnings.isEmpty)
        XCTAssertNil(LoomCompilerXPCInterface.decodeWarnings(Data("[[1, 2]]".utf8), source: "Text(\"a\")"))
        XCTAssertNil(LoomCompilerXPCInterface.decodeWarnings(Data("not json".utf8), source: ""))
    }

    func testDiagnosticWireRoundTripAndMutationFuzz() throws {
        let source = "👩🏾‍🚀\r\núnico"
        let messages = [(message: "Code", line: 1, column: 2),
                        (message: String(repeating: "x", count: 511) + "☕", line: 2, column: 1)]
        let bytes = try XCTUnwrap(LoomCompilerXPCInterface.encodeWarnings(messages))
        let slice = (Data([7, 8, 9]) + bytes).dropFirst(3)
        let decoded = try XCTUnwrap(LoomCompilerXPCInterface.decodeWarnings(slice, source: source))
        XCTAssertEqual(decoded.map(\.message), ["Code", String(repeating: "x", count: 511)])
        XCTAssertEqual(decoded.map(\.column), [2, 1])
        XCTAssertEqual(LoomCompilerXPCInterface.decodeWarnings(slice, source: "")?.count, 0)
        for length in 0..<slice.count { XCTAssertNil(LoomCompilerXPCInterface.decodeWarnings(slice.prefix(length), source: source)) }
        var random: UInt64 = 0x77d8_ffa1_61a3_bc09
        for _ in 0..<2048 {
            random ^= random << 13
            random ^= random >> 7
            random ^= random << 17
            var mutated = slice
            mutated[mutated.startIndex + Int(random % UInt64(mutated.count))] ^= UInt8(truncatingIfNeeded: random >> 32)
            if let result = LoomCompilerXPCInterface.decodeWarnings(mutated, source: source) {
                XCTAssertLessThanOrEqual(result.count, LoomCompilerXPCInterface.maximumWarnings)
                XCTAssertTrue(result.allSatisfy { $0.message.utf8.count <= LoomCompilerXPCInterface.maximumDiagnosticBytes })
            }
        }
    }

    func testSourceMapChecksUTF16ExtentAndRepeatedNodes() throws {
        let source = "👩🏾‍🚀"
        let extent = source.utf16.count
        let map: [Int32: Range<Int>] = [0: 0..<extent]
        let bytes = LoomCompilerXPCInterface.encodeSourceMap(map)
        let slice = (Data([0, 0, 0]) + bytes).dropFirst(3)
        XCTAssertEqual(LoomCompilerXPCInterface.decodeSourceMap(slice, nodeCount: 2, sourceUTF16Count: extent), map)
        XCTAssertNil(LoomCompilerXPCInterface.decodeSourceMap(slice, nodeCount: 2, sourceUTF16Count: 1))
        XCTAssertNil(LoomCompilerXPCInterface.decodeSourceMap(bytes + bytes, nodeCount: 2, sourceUTF16Count: extent))
        XCTAssertNil(LoomCompilerXPCInterface.decodeSourceMap(bytes.dropLast(), nodeCount: 2, sourceUTF16Count: extent))
    }

    func testTheAppSwitchesCompilationToTheService() throws {
        let saved = LoomCompilation.compile
        let savedWithModules = LoomCompilation.compileWithModules
        let savedEdit = LoomCompilation.editSource
        let savedEncoded = LoomCompilation.compileEncoded
        defer {
            LoomCompilation.compile = saved
            LoomCompilation.compileWithModules = savedWithModules
            LoomCompilation.editSource = savedEdit
            LoomCompilation.compileEncoded = savedEncoded
        }
        client.installCompiler()
        let edit = try XCTUnwrap(LoomCompilation.editSource)
        let source = #"Text("old").id("title")"#
        XCTAssertEqual(try edit(source, ["op": "set", "element": "title", "parameter": "0", "value": #""new""#]), #"Text("new").id("title")"#)
        XCTAssertThrowsError(try edit(source, ["op": "unwrap", "element": "title"]))
        let doc = try LoomCompilation.document("Text(\"hi\")", prelude: nil, libraries: nil, trust: .untrusted)
        XCTAssertEqual(doc.nodes.count, 1)
        XCTAssertEqual(try LoomCompilation.encoded("Text(\"hi\")", prelude: nil, libraries: nil, trust: .untrusted), doc.encoded(), "the user prelude warm-up gets the service's bytes without a decode in the app")
        XCTAssertThrowsError(try LoomCompilation.document("Nope()", prelude: nil, libraries: nil, trust: .untrusted))
    }

    func testTelegramReadDeclarationsAreScopedToAppCompiles() throws {
        let source = """
        import telegram
        import views from "./views.loom"
        state contacts = [] from telegram.contacts.list()
        views.Content()
        """
        let modules: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: "component Content { Text(\"Contacts\") }")
        }
        let (document, _) = try client.compile(source, prelude: nil, trust: .app, modules: modules, includeTelegramReads: true)
        XCTAssertTrue(document.functions.contains("telegram.contacts.list"))
        for (trust, includeTelegramReads) in [(LoomTrust.app, false), (.user, true), (.untrusted, true)] {
            XCTAssertThrowsError(try client.compile(source, prelude: nil, trust: trust, modules: modules, includeTelegramReads: includeTelegramReads)) { error in
                XCTAssertEqual((error as? LoomCompilation.Failure)?.message, "unknown library telegram")
            }
        }
    }
}
