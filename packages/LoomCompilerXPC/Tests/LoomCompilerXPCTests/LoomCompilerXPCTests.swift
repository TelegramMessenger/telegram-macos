import XCTest
import LoomCompiler
import LoomCompilerServer
@testable import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import LoomTools
import LoomUI
import LoomTelegramLab

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = LoomCompilerXPCInterface.service()
        connection.exportedObject = LoomCompileSession()
        connection.resume()
        return true
    }
}

final class LoomCompilerXPCTests: XCTestCase {
    private final class TelegramBackend: TelegramReadBackend {
        let visibleChat: Value = ["id": "peer:2:42", "peerId": "peer:2:42", "peer": ["title": "Design"]]
        let visibleMessage: Value = ["id": "message:2:42:0:7", "peerId": "peer:2:42", "text": "Ready for review"]
        var requests: [TelegramReadSource] = []
        var requestedPeerIds: [String] = []
        let visibility: TelegramReadVisibility

        init(isPrivate: Bool = false) {
            visibility = TelegramReadVisibility(hiddenPeerIds: ["peer:0:8"], isPrivate: isPrivate)
        }

        func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
                   emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
            visibility.start(source, arguments: arguments, emit: emit, complete: complete) { arguments, emit, _ in
                requests.append(source)
                switch source {
                case .chatsList:
                    emit(["items": [visibleChat, ["id": "peer:0:8", "peerId": "peer:0:8", "peer": ["title": "Hidden"]]]])
                case .chatsLastMessages:
                    if let peerId = arguments.peerId(0) { requestedPeerIds.append(peerId.string) }
                    emit([visibleMessage, ["id": "message:0:8:0:1", "peerId": "peer:0:8", "text": "Hidden message"]])
                case .chatsPeerUnread:
                    emit(["unreadCount": 1])
                case .messagesTop, .messagesWatch, .messagesGet:
                    emit(visibleMessage)
                case .messagesAround:
                    emit(["items": [visibleMessage]])
                case .messagesLoad:
                    emit(["status": "ready", "messages": [visibleMessage]])
                default:
                    XCTFail("Unexpected Telegram read: \(source)")
                }
                return {}
            }
        }
    }

    let delegate = ListenerDelegate()
    var listener: NSXPCListener!
    var client: LoomCompilerClient!

    override func setUp() {
        listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        let endpoint = listener.endpoint
        client = LoomCompilerClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
    }

    override func tearDown() {
        listener.invalidate()
    }

    #if !APP_STORE
    func testDeveloperRequestCrossesXPCWithValidatedFields() {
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

    func testCompilesOverXPCWithSourceMapsAndTheSameBytes() throws {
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
        func check(_ body: String) throws -> [[String: Any]] {
            try client.diagnoseDeveloperPlugin(source, sourceID: main) { _, _ in LoomModuleSource(id: module, text: body) }
        }
        let warning = try XCTUnwrap(try check("component Tile(items) {\n\n\nfor row in items { Text(row) }\n}").first)
        XCTAssertEqual(warning["severity"] as? String, "warning")
        XCTAssertEqual(warning["file"] as? String, module)
        XCTAssertEqual(warning["line"] as? Int, 4)
        XCTAssertGreaterThan(warning["column"] as? Int ?? 0, 0)
        let errors = try client.diagnoseDeveloperPlugin("VStack {\nMissingComponent()\n}", sourceID: main) { _, _ in
            throw LoomCompilation.Failure(message: "Unexpected import")
        }
        let error = try XCTUnwrap(errors.last)
        XCTAssertEqual(error["severity"] as? String, "error")
        XCTAssertEqual(error["file"] as? String, main)
        XCTAssertEqual(error["line"] as? Int, 2)
        XCTAssertGreaterThan(error["column"] as? Int ?? 0, 0)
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

    func testPreparedPreludeChangesKeepTheDocumentAndSourceMapInSync() throws {
        let source = "Card().id(\"card\")"
        for label in ["one", "one", "two", "one"] {
            let prelude = "component Card { Text(\"\(label)\") }"
            let expected = try LoomCompiler.compileWithSourceMap(source, prelude: prelude, trust: .app)
            let output = LoomCompileSession.run(Data(source.utf8), prelude: Data(prelude.utf8), trust: Int32(LoomTrust.app.rawValue))
            XCTAssertEqual(output.bytes, expected.document.encoded())
            XCTAssertEqual(
                LoomCompilerXPCInterface.decodeSourceMap(try XCTUnwrap(output.map), nodeCount: expected.document.nodes.count, sourceUTF16Count: source.utf16.count),
                expected.sourceMap
            )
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

    func testModuleImportsUseTheHostResolverOverXPC() throws {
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
        for length in 0..<slice.count {
            XCTAssertNil(LoomCompilerXPCInterface.decodeWarnings(slice.prefix(length), source: source))
        }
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
        let savedEncoded = LoomCompilation.compileEncoded
        defer {
            LoomCompilation.compile = saved
            LoomCompilation.compileWithModules = savedWithModules
            LoomCompilation.compileEncoded = savedEncoded
        }
        client.installCompiler()
        let doc = try LoomCompilation.document("Text(\"hi\")", prelude: nil, libraries: nil, trust: .untrusted)
        XCTAssertEqual(doc.nodes.count, 1)
        XCTAssertEqual(try LoomCompilation.encoded("Text(\"hi\")", prelude: nil, libraries: nil, trust: .untrusted), doc.encoded(), "the user prelude warm-up gets the service's bytes without a decode in the app")
        XCTAssertThrowsError(try LoomCompilation.document("Nope()", prelude: nil, libraries: nil, trust: .untrusted))
    }

    func testTelegramDataGalleryLoadsVisibleChatsAndMessagesWithHiddenChatsConfigured() throws {
        let saved = LoomCompilation.compile
        let savedWithModules = LoomCompilation.compileWithModules
        let savedEncoded = LoomCompilation.compileEncoded
        defer {
            LoomCompilation.compile = saved
            LoomCompilation.compileWithModules = savedWithModules
            LoomCompilation.compileEncoded = savedEncoded
        }
        client.installCompiler()
        let backend = TelegramBackend()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry().merged(with: TelegramReadLibrary.make(backend: backend))
        let page = LoomGalleryPage(id: "telegram-data", title: "Telegram data", summary: "", source: try XCTUnwrap(TelegramReadLibrary.gallerySource))
        let config = LoomGallery.configuration(page, context: context, prelude: nil, completion: LoomCompletionData())
        let editor = LoomEditorView(config)
        XCTAssertNil(editor.errorText)
        XCTAssertTrue(LoomCompilation.lastWarnings.isEmpty)
        let preview = try XCTUnwrap(editor.preview)
        XCTAssertEqual(preview.runtime.value(of: "chats"), ["items": [backend.visibleChat], "nextCursor": .null, "hasEarlier": false, "hasLater": false])
        XCTAssertEqual(preview.runtime.value(of: "unreadSummary"), .null)
        XCTAssertEqual(backend.requests, [.chatsList])
        XCTAssertNil(preview.element(id: "peer:0:8"))

        let chat = try XCTUnwrap(preview.element(id: "peer:2:42"))
        preview.runtime.perform(action: try XCTUnwrap(chat.style.onTap), on: chat)
        _ = preview.runtime.flush()
        XCTAssertEqual(backend.requestedPeerIds, ["peer:2:42"])
        XCTAssertEqual(preview.runtime.value(of: "messages"), [backend.visibleMessage])
        XCTAssertEqual(preview.runtime.value(of: "topMessage"), backend.visibleMessage)

        preview.runtime.set("selected", "peer:0:8")
        _ = preview.runtime.flush()
        XCTAssertEqual(backend.requestedPeerIds, ["peer:2:42"])
        XCTAssertEqual(preview.runtime.value(of: "messages"), [])
    }

    func testTelegramDataGalleryShowsWhyReadsAreSuspended() throws {
        let backend = TelegramBackend(isPrivate: true)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry().merged(with: TelegramReadLibrary.make(backend: backend))
        let source = try XCTUnwrap(TelegramReadLibrary.gallerySource)
        let document = try LoomCompiler.compile(source, libraries: context.libraries, trust: .app)
        let preview = LoomView(document: document, context: context, trust: .app)
        XCTAssertEqual(preview.element(id: "suspended")?.style.text, "Suspended: Hidden Chats is unlocked")
        XCTAssertTrue(backend.requests.isEmpty)
        XCTAssertNil(preview.element(id: "chat-list"))
        XCTAssertNil(preview.element(id: "view-tabs"))
    }

    func testTelegramShowcasePagesCompileOverXPCWithoutDiagnostics() throws {
        let saved = LoomCompilation.compile
        let savedWithModules = LoomCompilation.compileWithModules
        let savedEncoded = LoomCompilation.compileEncoded
        defer {
            LoomCompilation.compile = saved
            LoomCompilation.compileWithModules = savedWithModules
            LoomCompilation.compileEncoded = savedEncoded
        }
        client.installCompiler()
        XCTAssertEqual(TelegramReadLibrary.galleryPages.count, 26)
        for demo in TelegramReadLibrary.galleryPages {
            let backend = TelegramReadMockBackend()
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = LoomTelegramLibraries.registry().merged(with: TelegramReadLibrary.make(backend: backend))
            let page = LoomGalleryPage(id: demo.id, section: demo.section, title: demo.title, summary: demo.summary, source: demo.source)
            let config = LoomGallery.configuration(page, context: context, prelude: nil, completion: LoomCompletionData())
            let editor = LoomEditorView(config)
            XCTAssertNil(editor.errorText, "\(demo.id): \(editor.errorText ?? "")")
            XCTAssertTrue(LoomCompilation.lastWarnings.isEmpty, "\(demo.id) warnings: \(LoomCompilation.lastWarnings)")
            let preview = try XCTUnwrap(editor.preview, demo.id)
            XCTAssertGreaterThan(preview.elements(where: { _ in true }, limit: 1024).count, 5, demo.id)
            if demo.id == "telegram-data" {
                XCTAssertTrue(backend.requests.map(\.source).contains(.chatsList))
                XCTAssertTrue(backend.requests.map(\.source).contains(.chatsUnreadSummary))
            }
        }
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
