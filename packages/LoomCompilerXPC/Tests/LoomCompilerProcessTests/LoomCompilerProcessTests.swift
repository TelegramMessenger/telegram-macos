import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import LoomAssetClient
import LoomAssetHelper
import LoomCompiler
import LoomCompilerServer
import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import XCTest

private final class RecordingBackend: IsolatedBackend {
    private let lock = NSLock()
    private var frames: [Data] = []
    private var started = 0

    var launches: Int { lock.withLock { started } }
    func sent(_ text: String) -> Int { lock.withLock { frames.filter { $0.range(of: Data(text.utf8)) != nil }.count } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let link = try ProcessIsolatedBackend(directory: LoomCompilerProcessTests.programs).launch(helper, events: events)
        lock.withLock { started += 1 }
        return Connection(link) { [self] frame in lock.withLock { frames.append(frame) } }
    }

    private final class Connection: IsolatedConnection {
        private let link: IsolatedConnection
        private let record: (Data) -> Void

        init(_ link: IsolatedConnection, record: @escaping (Data) -> Void) {
            self.link = link
            self.record = record
        }

        func send(_ frame: Data) {
            record(frame)
            link.send(frame)
        }

        func terminate() { link.terminate() }
    }
}

private final class PatientService: IsolatedService {
    static let patience: TimeInterval = 60
    private let service: IsolatedService

    init(_ service: IsolatedService) { self.service = service }

    convenience init(_ helper: IsolatedHelper, backend: IsolatedBackend) {
        var limits = helper.limits
        limits.startupTime = Self.patience
        limits.requestLifetime = Self.patience
        self.init(IsolatedTransport(helper: helper, backend: backend, limits: limits))
    }

    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        service.submit(operation, message: message, timeout: Self.patience, priority: priority, progress: progress, completion: completion)
    }

    func lease(onLoss: @escaping () -> Void) -> IsolatedLease { service.lease(onLoss: onLoss) }
    func endIfIdle() { service.endIfIdle() }
}

final class LoomCompilerProcessTests: XCTestCase {
    private static let build = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #if os(Windows)
    private static let helpers: [IsolatedHelper] = [.loomCompile, .loomAssets]
    fileprivate static let programs = try! IsolatedHelperFolder.make(Dictionary(uniqueKeysWithValues: helpers.map { ($0.name, $0.name) }), files: helpers.flatMap(\.files).map(build.appendingPathComponent).filter { FileManager.default.fileExists(atPath: $0.path) })

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    fileprivate static let programs = build
    #endif
    private static let main = "documents/main.loom"
    private static let archive = "UEsDBBQAAAAAAAAAIVx77Sl4DwAAAA8AAAALAAAAcGx1Z2luLmpzb257ImlkIjoic2FtcGxlIn1QSwMEFAAAAAgAAAAhXOzAA+kQAAAA3AAAABMAAABkb2N1bWVudHMvbWFpbi5sb29tC0mtKNFQ8shU0uQKGW5MAFBLAQIUAxQAAAAAAAAAIVx77Sl4DwAAAA8AAAALAAAAAAAAAAAAAACkgQAAAABwbHVnaW4uanNvblBLAQIUAxQAAAAIAAAAIVzswAPpEAAAANwAAAATAAAAAAAAAAAAAACkgTgAAABkb2N1bWVudHMvbWFpbi5sb29tUEsFBgAAAAACAAIAegAAAHkAAAAAAA=="
    private static let parts: LoomModuleResolver = { path, _ in
        guard path == "./parts.loom" else { throw LoomCompilation.Failure(message: "no file \(path)") }
        return LoomModuleSource(id: "documents/parts.loom", text: "component Tile { Text(\"Notes\") }")
    }
    private let backend = RecordingBackend()
    private lazy var service = PatientService(.loomCompile, backend: backend)
    private lazy var client = LoomCompilerClient { [service] in service }
    private var earlier: Set<HelperProcesses.ID> = []

    override func setUp() { earlier = Set(running(.loomCompile) + running(.loomAssets)) }

    private func running(_ helper: IsolatedHelper = .loomCompile) -> [HelperProcesses.ID] {
        HelperProcesses.running(helper.name).filter { !earlier.contains($0) }
    }

    private func awaitTrue(_ description: String, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: PatientService.patience)
        while !condition() {
            guard Date() < limit else { return XCTFail("timed out: " + description) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func stop(_ helper: IsolatedHelper = .loomCompile) throws -> HelperProcesses.ID {
        let process = try XCTUnwrap(running(helper).first)
        XCTAssertTrue(HelperProcesses.stop(process))
        return process
    }

    private func start<Value>(_ work: @escaping () throws -> Value) -> (XCTestExpectation, () -> Result<Value, Error>?) {
        let done = expectation(description: "answer")
        var result: Result<Value, Error>?
        Thread.detachNewThread {
            result = Result(catching: work)
            done.fulfill()
        }
        return (done, { result })
    }

    private func value<Value>(_ work: @escaping () throws -> Value) throws -> Value {
        let (done, result) = start(work)
        wait(for: [done], timeout: PatientService.patience)
        return try XCTUnwrap(result()).get()
    }

    private func outcome(_ operation: IsolatedOperationID, _ payload: Data) -> Result<Data, IsolatedServiceError> {
        Result { try service.submitAndWait(operation, payload: payload, timeout: PatientService.patience) }.mapError { $0 as? IsolatedServiceError ?? .unavailable }
    }

    private func assertFails(_ expected: String, line: UInt = #line, _ work: () throws -> Any) {
        XCTAssertThrowsError(try work(), line: line) { error in
            let message = (error as? LoomCompilation.Failure)?.message ?? String(describing: error)
            XCTAssertTrue(message.contains(expected), message, line: line)
        }
    }

    private func skin(_ fields: [String: Any]) throws -> Data {
        let manifest: [String: Any] = ["id": "sample", "name": "Sample", "author": "Test", "version": 1, "minimumBuild": 10, "maximumBuild": 20, "minimumLoom": 1, "maximumLoom": 10]
        return try JSONSerialization.data(withJSONObject: fields.merging(["manifest": manifest]) { first, _ in first })
    }

    func testTheProgramAnswersLikeTheCompilerWithAccessToFiles() throws {
        let open = PatientService(HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in LoomCompileService.answer(request) })
        let local = LoomCompilerClient { open }
        let addon = """
        import parts from "./parts.loom"
        import store
        import telegram
        state contacts = nil from telegram.contacts.list()
        on save() { store.set("name", "Ada") }
        VStack { parts.Tile(); EmptyState(text: "Nothing yet"); TextButton(title: "Save") { save() } }
        """
        let imports = (LoomBuiltinModules.names + LoomTelegramModules.names.map { "telegram:" + $0 }).enumerated().map { "import m\($0) from \"\($1)\"\n" }.joined()
        let sources: [(String, (LoomCompilerClient) throws -> Data)] = [
            ("screen", { try $0.compileEncoded("import format\nstate n = 1536\nText(format.bytes(n))", prelude: nil, trust: .app) }),
            ("built-in modules", { try $0.compileEncoded(imports + "Text(str(m0.len([3, 4, 0])))", prelude: nil, trust: .app) }),
            ("add-on", { try $0.compilePlugin(addon, sourceID: Self.main, modules: Self.parts).encoded() }),
            ("widget", { try $0.compileWidget("state n = 0\nVStack { Text(str(n)); Button(\"More\") { n += 1 } }").document.encoded() }),
            ("skin", { [self] in
                let package = try $0.compileSkin(skin(["screens": ["main": "SectionGap()"]]), build: 15)
                XCTAssertEqual(package.failures, [:])
                return try XCTUnwrap(package.document("main")).encoded()
            }),
        ]
        for (name, compile) in sources {
            XCTAssertEqual(try compile(client), try compile(local), name)
        }
        XCTAssertEqual(running().count, 1)
        XCTAssertEqual(backend.launches, 1)
    }

    func testTheAppFindsAndUsesTheProgramBesideIt() throws {
        XCTAssertTrue(LoomCompilerClient.isServiceBundled)
        let previous = (Platform.current, LoomCompilation.compile)
        defer {
            Platform.install(previous.0)
            LoomCompilation.compile = previous.1
        }
        ProcessIsolatedBackend.install(directory: Self.programs)
        LoomCompilerClient.install()
        let compile = try XCTUnwrap(LoomCompilation.compile)
        var document: Document?
        awaitTrue("compiled") {
            document = try? compile("Text(\"Hi\")", nil, nil, .user).document
            return document != nil
        }
        XCTAssertEqual(document?.encoded(), try LoomCompiler.compile("Text(\"Hi\")").encoded())
        XCTAssertEqual(running().count, 1)
    }

    func testAMissingImportIsNamed() throws {
        assertFails("no file ./gone.loom") { try client.compilePlugin("import gone from \"./gone.loom\"\ngone.Tile()", sourceID: Self.main, modules: Self.parts) }
        assertFails("unknown built-in module loom:gone") { try client.compile("import gone from \"loom:gone\"\nText(\"Hi\")", prelude: nil, trust: .user) }
        assertFails("require") { try client.compileWidget("import gone from \"./gone.loom\"\ngone.Tile()") }
        XCTAssertEqual(backend.launches, 1)
    }

    func testDamagedInputIsRefusedAndTheProgramKeepsRunning() throws {
        XCTAssertNoThrow(try client.compileWidget("Text(\"first\")"))
        let first = running()
        let nested = String(repeating: "VStack { ", count: 5_000) + String(repeating: "}", count: 5_000)
        for source in ["Text(", "\u{0}", "}", "component", "import", nested] {
            XCTAssertThrowsError(try client.compile(source, prelude: nil, trust: .user))
            XCTAssertThrowsError(try client.compileWidget(source))
        }
        let binary = LoomCompileRequest(Data([0xff, 0xfe, 0x00]), profile: .screen, trust: .user)
        guard case let .failed(failure)? = LoomCompileReply(try outcome(.loomCompile, binary.encode()).get(), to: binary) else { return XCTFail("compiled bytes that are not text") }
        XCTAssertEqual(failure.message, "bad request")
        for data in [Data("{".utf8), Data([0xff]), try skin(["bytecode": "abcd"]), try skin(["screens": ["code.loomb": "abc"]])] {
            XCTAssertThrowsError(try client.compileSkin(data, build: 15))
        }
        XCTAssertEqual(outcome(.loomDeveloperCall, Data([0xff])), .failure(.rejected(.malformedInput)))
        XCTAssertNoThrow(try client.compileWidget("Text(\"last\")"))
        XCTAssertEqual(running(), first)
        XCTAssertEqual(backend.launches, 1)
    }

    func testInputAboveTheLimitNeverReachesAProgram() throws {
        let limit = LoomCompilerXPCInterface.maximumSourceBytes, text = "Text(\"Hi\")\n"
        let comment = { (bytes: Int) in text + "//" + String(repeating: "a", count: bytes - text.utf8.count - 2) }
        assertFails("larger than 512 KB") { try client.compile(comment(limit + 1), prelude: nil, trust: .user) }
        assertFails("64 KiB") { try client.compileWidget(comment(LoomWidgetProfile.maximumSourceBytes + 1)) }
        assertFails("Skin too large") { try client.compileSkin(Data(count: LoomSkinPackage.maxInput + 1), build: 15) }
        XCTAssertEqual(outcome(.loomCompile, LoomCompileRequest(Data(count: limit + 1)).encode()), .failure(.invalidRequest))
        XCTAssertEqual(backend.launches, 0)
        XCTAssertNoThrow(try client.compile(comment(limit), prelude: nil, trust: .user))
        XCTAssertEqual(backend.launches, 1)
    }

    func testTwoRequestsRunInOneProgramAtOnce() throws {
        XCTAssertNoThrow(try client.compileWidget("Text(\"first\")"))
        let process = try stop(), client = client
        let requests = ["one", "two"].map { name in (name, start { try client.compileWidget("Text(\"\(name)\")").document.encoded() }) }
        awaitTrue("sent") { backend.sent("one") == 1 && backend.sent("two") == 1 }
        XCTAssertTrue(HelperProcesses.resume(process))
        wait(for: requests.map(\.1.0), timeout: PatientService.patience)
        for (name, (_, result)) in requests {
            XCTAssertEqual(try result()?.get(), try LoomCompiler.compile("Text(\"\(name)\")", trust: .untrusted).encoded())
        }
        XCTAssertEqual(running(), [process])
    }

    func testAKilledProgramFailsItsRequestAndTheNextOneStartsAgain() throws {
        XCTAssertNoThrow(try client.compileWidget("Text(\"first\")"))
        let first = try stop(), client = client
        let (done, lost) = start { try client.compileWidget("Text(\"lost\")") }
        awaitTrue("sent") { backend.sent("lost") == 1 }
        XCTAssertTrue(HelperProcesses.end(first))
        wait(for: [done], timeout: PatientService.patience)
        assertFails("unavailable") { try XCTUnwrap(lost()).get() }
        XCTAssertNoThrow(try client.compileWidget("Text(\"lost\")"))
        let second = try XCTUnwrap(running().first)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(HelperProcesses.end(second))
        awaitTrue("ended") { !running().contains(second) }
        XCTAssertNoThrow(try client.compilePlugin("import parts from \"./parts.loom\"\nparts.Tile()", sourceID: Self.main, modules: Self.parts))
        XCTAssertEqual(backend.launches, 3)
    }

    func testArchivesAndCardsAreReadByTheOtherProgram() throws {
        let service = PatientService(.loomAssets, backend: backend), assets = LoomAssetClient.isolated { service }
        let archive = try XCTUnwrap(Data(base64Encoded: Self.archive))
        let files = ["plugin.json": Data("{\"id\":\"sample\"}".utf8), "documents/main.loom": Data(String(repeating: "Text(\"Hi\")\n", count: 20).utf8)]
        XCTAssertEqual(try value { try assets.files(archive, operation: .archive) }, files)
        let package = try PropertyListSerialization.data(fromPropertyList: ["files": files], format: .binary, options: 0)
        XCTAssertEqual(try value { try assets.files(package, operation: .installedPackage) }, files)
        let card = Data("{\"kind\":\"poll\",\"title\":\"Обед 🍲\",\"options\":[\"да\",\"нет\"],\"count\":2,\"share\":0.5,\"open\":true,\"note\":null}".utf8)
        XCTAssertEqual(try value { try assets.value(card, operation: .json) }, .record([
            "kind": .string("poll"), "title": .string("Обед 🍲"), "options": .list([.string("да"), .string("нет")]), "count": .int(2), "share": .double(0.5), "open": .bool(true), "note": .null,
        ]))
        let process = running(.loomAssets)
        XCTAssertEqual(process.count, 1)
        for damaged in [archive.dropLast(), archive.dropFirst(), Data(archive.prefix(100)), Data(repeating: 0x50, count: 1 << 20)] {
            XCTAssertThrowsError(try value { try assets.files(Data(damaged), operation: .archive) }) { XCTAssertEqual($0 as? LoomAssetClient.Failure, .malformed) }
        }
        for damaged in ["{", "[1", "\u{0}", String(repeating: "[", count: 100_000)] {
            XCTAssertThrowsError(try value { try assets.value(Data(damaged.utf8), operation: .json) }) { XCTAssertEqual($0 as? LoomAssetClient.Failure, .malformed) }
        }
        XCTAssertEqual(running(.loomAssets), process)
        XCTAssertTrue(HelperProcesses.end(try stop(.loomAssets)))
        awaitTrue("ended") { running(.loomAssets).isEmpty }
        XCTAssertEqual(try value { try assets.value(Data("[1]".utf8), operation: .json) }, .list([.int(1)]))
    }

    func testAProgramOutsideTheSandboxRefusesToRunAndAMissingOneIsUnavailable() throws {
        for helper in [IsolatedHelper.loomCompile, .loomAssets] {
            let program = Process()
            program.executableURL = URL(fileURLWithPath: try XCTUnwrap(helper.program(in: Self.programs)))
            program.standardInput = FileHandle.nullDevice
            try program.run()
            program.waitUntilExit()
            XCTAssertEqual(program.terminationStatus, 1, helper.name)
        }
        let missing = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: Self.programs.appendingPathComponent("gone"))).isolatedService(.loomCompile)
        assertFails("the Loom compiler service is unavailable") { try LoomCompilerClient { missing }.compileWidget("Text(\"Hi\")") }
    }
}
