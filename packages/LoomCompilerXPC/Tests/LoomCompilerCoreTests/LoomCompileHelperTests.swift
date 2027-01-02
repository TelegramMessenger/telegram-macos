import Foundation
import LoomApp
import LoomCompilerContract
import LoomCompilerCore
import PlatformServices
import XCTest

final class LoomCompileHelperTests: XCTestCase {
    private let main = "documents/main.loom"
    private let helpers = HeadlessIsolatedHelpers()
    private var override: HeadlessIsolatedHelpers.Answer?
    private lazy var service = Platform.headless(isolatedHelpers: helpers).isolatedService(.loomCompile)

    override func setUp() {
        helpers.handle(IsolatedHelper.loomCompile.name) { [unowned self] request, answer in
            if let override = self.override { return answer(override) }
            switch LoomCompileHelper.answer(request) {
            case let .success(payload): answer(.reply(payload))
            case let .failure(code): answer(.failure(code))
            }
        }
    }

    private func request(_ source: String, _ profile: LoomCompileProfile = .plugin, modules: [LoomCompileRequest.Import: LoomCompileRequest.Module]? = [:]) -> LoomCompileRequest {
        var request = LoomCompileRequest(Data(source.utf8), profile: profile)
        request.sourceID = main
        request.modules = modules
        return request
    }

    private func send(_ operation: IsolatedOperationID, _ payload: Data) -> Result<Data, IsolatedServiceError> {
        Result { try service.submitAndWait(operation, payload: payload, timeout: 10) }.mapError { $0 as? IsolatedServiceError ?? .unavailable }
    }

    private func compile(_ request: LoomCompileRequest) throws -> LoomCompileReply {
        try XCTUnwrap(LoomCompileReply(try send(.loomCompile, request.encode()).get(), to: request))
    }

    private func document(_ reply: LoomCompileReply) throws -> Document {
        guard case let .compiled(document, _, _) = reply else { throw LoomCompileRefusal("not compiled: \(reply)") }
        return try Document(data: document)
    }

    func testAWidgetCompilesLikeTheLocalCompiler() throws {
        let source = "state n = 1\nVStack {\n    Text(\"a\").frame(height: 20).padding(bottom: 4)\n    Button(\"b\") { n += 1 }\n}"
        let local = LoomSourceCompiler.compile(Data(source.utf8), profile: .widget, trust: 0, sourceID: main)
        guard case let .compiled(document, sourceMap, warnings) = try compile(request(source, .widget, modules: nil)) else { return XCTFail("not compiled") }
        XCTAssertEqual(document, local.bytes)
        XCTAssertEqual(warnings, local.warnings)
        let nodes = try Document(data: document).nodeCount
        XCTAssertEqual(LoomCompilerXPCInterface.decodeSourceMap(sourceMap, nodeCount: nodes, sourceUTF16Count: source.utf16.count),
                       LoomCompilerXPCInterface.decodeSourceMap(try XCTUnwrap(local.map), nodeCount: nodes, sourceUTF16Count: source.utf16.count))
        guard case let .failed(failure) = try compile(request("VStack {\n  Foo()\n}", .widget)) else { return XCTFail("compiled an unknown view") }
        XCTAssertEqual([failure.line, failure.column], [2, 3])
        XCTAssertTrue(failure.message.contains("unknown view Foo"))
    }

    func testTheHelperAsksForEveryMissingImportAtOnceAndOnlyForThose() throws {
        let left = LoomCompileRequest.Import(path: "./left.loom", importer: main), right = LoomCompileRequest.Import(path: "./right.loom", importer: main)
        let detail = LoomCompileRequest.Import(path: "./detail.loom", importer: "documents/left.loom")
        var input = request("import left from \"./left.loom\"\nimport right from \"./right.loom\"\nleft.Tile()\nright.Tile()")
        XCTAssertEqual(try compile(input), .imports([left, right]))
        input.modules = [left: .source(LoomModuleSource(id: "documents/left.loom", text: "import \"./detail.loom\"; component Tile { Text(caption) }")),
                         right: .source(LoomModuleSource(id: "documents/right.loom", text: "component Tile { Text(\"Right\") }"))]
        XCTAssertEqual(try compile(input), .imports([detail]))
        input.modules?[detail] = .source(LoomModuleSource(id: "documents/detail.loom", text: "let caption = \"Linked\""))
        XCTAssertGreaterThan(try document(compile(input)).nodeCount, 0)
        input.modules?[detail] = .refused("signature rejected")
        guard case let .failed(failure) = try compile(input) else { return XCTFail("compiled a refused module") }
        XCTAssertTrue(failure.message.contains("signature rejected"))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomCompile.name), 1)
    }

    func testRequestsOneAfterAnotherRunOnTheSameThread() throws {
        var threads: [Thread] = []
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in
            LoomCompileHelper.answer(request, shaderError: { _ in
                threads.append(Thread.current)
                return nil
            })
        }
        for index in 0 ..< 3 {
            let input = LoomCompileRequest(Data("Text(\"\(index)\")".utf8), profile: .screen)
            let reply = LoomCompileReply(try service.submitAndWait(.loomCompile, payload: input.encode(), timeout: 20), to: input)
            guard case .compiled? = reply else { return XCTFail("not compiled: \(String(describing: reply))") }
        }
        XCTAssertEqual(threads.count, 3)
        XCTAssertEqual(Set(threads.map(ObjectIdentifier.init)).count, 1)
    }

    func testCompilesThatRunTogetherAnswerWithTheirOwnDocument() throws {
        let lock = NSLock()
        var running = 0, most = 0
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in
            lock.withLock {
                running += 1
                most = max(most, running)
            }
            Thread.sleep(forTimeInterval: 0.01)
            defer { lock.withLock { running -= 1 } }
            return LoomCompileHelper.answer(request)
        }
        let requests = (0 ..< 24).map { index in request("VStack {\n" + String(repeating: "Text(\"\(index)\")\n", count: 20 + index) + "}") }
        var replies = [Result<Data, Error>?](repeating: nil, count: requests.count)
        DispatchQueue.concurrentPerform(iterations: requests.count) { index in
            let priority: IsolatedRequestPriority = index % 3 == 0 ? .user : .background
            let reply = Result { try service.submitAndWait(.loomCompile, payload: requests[index].encode(), timeout: 20, priority: priority) }
            lock.withLock { replies[index] = reply }
        }
        for (request, reply) in zip(requests, replies) {
            let local = LoomSourceCompiler.compile(request.source, profile: .plugin, trust: 0, sourceID: main)
            guard case let .compiled(document, _, _)? = LoomCompileReply(try XCTUnwrap(reply).get(), to: request) else { return XCTFail("not compiled") }
            XCTAssertEqual(document, local.bytes)
        }
        XCTAssertTrue((2 ... IsolatedHelper.loomCompile.maximumConcurrentRequests).contains(most), "\(most) at once")
    }

    func testDiagnosticsNameTheModule() throws {
        let parts = LoomCompileRequest.Import(path: "./parts.loom", importer: main)
        var input = request("import \"./parts.loom\"\nstate members = []\nVStack { Tile(items: members) }", modules: [
            parts: .source(LoomModuleSource(id: "documents/parts.loom", text: "component Tile(items) {\n\n\nfor row in items { Text(row) }\n}")),
        ])
        input.checks = true
        guard case let .compiled(_, _, rows) = try compile(input), let row = rows.first else { return XCTFail("no diagnostics") }
        XCTAssertFalse(row.isError)
        XCTAssertEqual(row.file, "documents/parts.loom")
        XCTAssertEqual(row.line, 4)
    }

    func testForgedRequestsNeverReachTheHelper() throws {
        var forged = [LoomCompileRequest(Data("Text(\"a\")".utf8), profile: .plugin, trust: .app), LoomCompileRequest(Data("Text(\"a\")".utf8), profile: .widget, trust: .user),
                      LoomCompileRequest(Data(count: LoomWidgetProfile.maximumSourceBytes + 1), profile: .widget),
                      LoomCompileRequest(Data(count: LoomCompilerXPCInterface.maximumSourceBytes + 1), profile: .plugin)]
        var prelude = request("Card()")
        prelude.prelude = Data("component Card { Text(\"a\") }".utf8)
        var imports = request("Text(\"a\")")
        imports.modules = Dictionary(uniqueKeysWithValues: (0 ... 256).map { (.init(path: "./m\($0).loom", importer: main), .refused("no")) })
        forged += [prelude, imports]
        for request in forged { XCTAssertEqual(send(.loomCompile, request.encode()), .failure(.invalidRequest)) }
        let valid = request("Text(\"a\")").encode()
        for length in 0 ..< valid.count { XCTAssertNil(LoomCompileRequest(valid.prefix(length))) }
        XCTAssertNil(LoomCompileRequest(valid + Data([0])))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomCompile.name), 0)
    }

    func testHostileRepliesAreRefusedAndTheNextRequestRunsInANewHelper() throws {
        let known = LoomCompileRequest.Import(path: "./parts.loom", importer: main)
        let input = request("Text(\"a\")", .widget, modules: [known: .source(LoomModuleSource(id: "documents/parts.loom", text: "let a = 1"))])
        let row = LoomCompileDiagnostic(isError: true, file: main, line: 1, column: 1, message: "x")
        let compiled = LoomCompileReply.compiled(document: Data([1]), sourceMap: Data(), warnings: []).encode()
        let hostile = [
            Data(), Data([9]), compiled.dropLast(), compiled + Data([0]),
            LoomCompileReply.compiled(document: Data(count: LoomWidgetProfile.maximumDocumentBytes + 1), sourceMap: Data(), warnings: []).encode(),
            LoomCompileReply.compiled(document: Data([1]), sourceMap: Data(), warnings: Array(repeating: row, count: LoomCompilerXPCInterface.maximumWarnings + 1)).encode(),
            LoomCompileReply.imports([]).encode(), LoomCompileReply.imports([known]).encode(),
            LoomCompileReply.imports([.init(path: "./other.loom", importer: "/etc/passwd")]).encode(),
            LoomCompileReply.imports([.init(path: "./a.loom", importer: main), .init(path: "./a.loom", importer: main)]).encode(),
            LoomCompileReply.imports([.init(path: String(repeating: "a", count: 5000), importer: main)]).encode(),
            LoomCompileReply.imports((0 ..< 256).map { .init(path: "./\($0).loom", importer: main) }).encode(),
            LoomCompileReply.failed(row).encode().dropLast(),
        ].map { Data($0) }
        for (index, reply) in hostile.enumerated() {
            override = .unchecked(reply)
            XCTAssertEqual(send(.loomCompile, input.encode()), .failure(.invalidReply), "reply \(index)")
            override = nil
            XCTAssertNoThrow(try document(compile(input)))
        }
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.loomCompile.name), hostile.count + 1)
    }

    func testDeveloperCallsAreBoundedOnBothSides() throws {
        let valid = #"{"v":1,"id":"42","method":"read_file","token":"example","params":{"project":"demo"}}"#
        let call = LoomDeveloperCall(id: "42", method: "read_file", token: "example", params: ["project": "demo"])
        XCTAssertEqual(LoomDeveloperCall(try send(.loomDeveloperCall, Data(valid.utf8)).get()), call)
        for (field, value) in [(#""v":1"#, #""v":2"#), (#""id":"42""#, #""id":"""#), ("read_file", String(repeating: "m", count: 33)), ("project", String(repeating: "p", count: 17))] {
            XCTAssertEqual(send(.loomDeveloperCall, Data(valid.replacingOccurrences(of: field, with: value).utf8)), .failure(.rejected(.malformedInput)))
        }
        for reply in [LoomDeveloperCall(id: "", method: "m", token: nil, params: [:]), LoomDeveloperCall(id: "1", method: "m", token: nil, params: ["a": "", "b": "", "c": "", "d": "", "e": ""])] {
            override = .unchecked(reply.encode())
            XCTAssertEqual(send(.loomDeveloperCall, Data(valid.utf8)), .failure(.invalidReply))
        }
    }

    func testAnEditAnswersWithSourceOrABoundedMessage() throws {
        func edit(_ fields: [String: String]) throws -> Result<Data, LoomCompileRefusal>? {
            let request = try XCTUnwrap(LoomEditRequest(source: Data(#"Text("old").id("title")"#.utf8), fields: JSONEncoder().encode(fields), maximum: 1024))
            return LoomEditReply.decode(try send(.loomEditSource, request.encode()).get(), maximum: 1024)
        }
        XCTAssertEqual(try edit(["op": "set", "element": "title", "parameter": "0", "value": #""new""#])?.get(), Data(#"Text("new").id("title")"#.utf8))
        guard case let .failure(refusal)? = try edit(["op": "unwrap", "element": "title"]) else { return XCTFail("edited") }
        XCTAssertFalse(refusal.description.isEmpty)
        XCTAssertNil(LoomEditReply.decode(LoomEditReply.encode(.success(Data(count: 1025))), maximum: 1024))
    }

    func testASkinCompilesAndARefusedOneSaysWhy() throws {
        func skin(tokens: String) throws -> Result<Data, LoomCompileRefusal>? {
            let source = Data(#"{"manifest":{"id":"sample","name":"Sample","author":"Test","version":1,"minimumBuild":10,"maximumBuild":20,"minimumLoom":1,"maximumLoom":10},"style":{"tokens":{\#(tokens)}}}"#.utf8)
            let request = LoomSkinRequest(build: 15, source: try LoomSkinPackage.chain([(source, true)]))
            return LoomEditReply.decode(try send(.loomCompileSkin, request.encode()).get(), maximum: LoomSkinPackage.maxReply)
        }
        let package = try LoomSkinPackage.compiled(try XCTUnwrap(skin(tokens: #""bubbleRadius":12"#)).get(), build: 15)
        XCTAssertEqual(package.manifest.id, "sample")
        guard case let .failure(refusal)? = try skin(tokens: #""unknownToken":1"#) else { return XCTFail("compiled") }
        XCTAssertTrue(refusal.description.contains("Remove unknown token unknownToken"))
        XCTAssertEqual(send(.loomCompileSkin, Data("broken".utf8)), .failure(.invalidRequest))
    }
}
