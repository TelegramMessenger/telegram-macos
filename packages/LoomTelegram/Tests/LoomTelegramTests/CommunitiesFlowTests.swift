import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class CommunitiesFlowTests: XCTestCase {
    private let available = "9007199254740993"
    private let second = "9007199254740994"
    private let full = "9007199254740995"
    private let forbidden = "9007199254740996"

    private final class Calls {
        var updateSubject: ((Value) -> Void)?
        var updateTargets: ((Value) -> Void)?
        var updatePeers: ((Value) -> Void)?
        var peerArguments: [Value] = []
        var opened: [String] = []
        var completion: LoomCall?
        var results: [[Value]] = []
        var cancelled: [String] = []
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.intro.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("community.linkSubject") { _, _, update in
            calls.updateSubject = update
            return { calls.cancelled.append("subject") }
        }
        libraries.implementSource("community.linkTargets") { _, _, update in
            calls.updateTargets = update
            return { calls.cancelled.append("targets") }
        }
        libraries.implementSource("peers.get") { args, _, update in
            calls.peerArguments.append(args[0])
            calls.updatePeers = update
            return { calls.cancelled.append("peers") }
        }
        libraries.implementAction("community.openCreate") { _, call in
            calls.opened.append("create")
            calls.completion = call
        }
        libraries.implementAction("community.openAdd") { args, call in
            calls.opened.append(args[0].text)
            calls.completion = call
        }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "")
        XCTAssertNil(document.meta["presentation"])
        XCTAssertEqual(document.meta["analytics"], .string("community.intro"))

        let environment = DefaultEnvironment(strings: ["Communities.Chats_other": "%1$d chats"])
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func targets(limit: Int, availableCount: Int = 3) -> Value {
        func detail(_ linkedCount: Int, canManage: Bool = true) -> Value {
            .record(["canManage": .bool(canManage), "linkedCount": .int(linkedCount)])
        }
        return .record([
            "ids": .list([available, full, forbidden, second, "missing"].map(Value.string)),
            "details": .record([available: detail(availableCount), full: detail(10), forbidden: detail(0, canManage: false), second: detail(9)]),
            "limit": .int(limit),
        ])
    }

    private func peers(_ ids: [String]) -> Value {
        .list(ids.map { id in .record(["id": .string(id), "avatar": .string("peer:" + id), "title": .string("Community " + id)]) })
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func row(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(row(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    }

    func testSubjectUpdatesTheLocalizedHeader() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(texts(in: runtime).contains("Communities.Title"))
        XCTAssertTrue(texts(in: runtime).contains("Communities.SubtitleGroup"))
        XCTAssertFalse(texts(in: runtime).contains("Communities.AddToExisting"))
        XCTAssertNotNil(row("create", in: runtime))

        let update = try XCTUnwrap(calls.updateSubject)
        for (isBroadcast, isUser, key) in [(true, false, "Channel"), (false, true, "Bot"), (false, false, "Group")] {
            let subject: Value = .record(["isBroadcast": .bool(isBroadcast), "isUser": .bool(isUser),
                                          "avatar": .string("communitySubject:fixture"), "stackScale": .double(1.5)])
            update(subject)
            XCTAssertTrue(texts(in: runtime).contains("Communities.Subtitle" + key))
            XCTAssertEqual(runtime.value(of: "subject"), subject)
        }
    }

    func testTargetsRespectPermissionsAndLiveCapacityInListOrder() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let update = try XCTUnwrap(calls.updateTargets)
        update(targets(limit: 10))
        _ = runtime.flush()
        XCTAssertEqual(calls.peerArguments, [.list([]), .list([.string(available), .string(second)])])
        try XCTUnwrap(calls.updatePeers)(peers([available, second]))
        XCTAssertEqual(texts(in: runtime).suffix(5), [
            "Communities.AddToExisting", "Community " + available, "3 chats", "Community " + second, "9 chats",
        ])
        XCTAssertNil(row(full, in: runtime))
        XCTAssertNil(row(forbidden, in: runtime))

        update(targets(limit: 9, availableCount: 4))
        _ = runtime.flush()
        XCTAssertEqual(calls.peerArguments.last, .list([.string(available)]))
        XCTAssertTrue(texts(in: runtime).contains("4 chats"))
        XCTAssertNil(row(second, in: runtime))
        XCTAssertTrue(runtime.handle("open", [.string(second)]))
        XCTAssertEqual(calls.opened, [])

        update(targets(limit: 4, availableCount: 4))
        XCTAssertFalse(texts(in: runtime).contains("Communities.AddToExisting"))
        XCTAssertNil(row(available, in: runtime))
        XCTAssertEqual(runtime.value(of: "targets"), targets(limit: 4, availableCount: 4))
        runtime.stopSources()
        XCTAssertTrue(calls.cancelled.contains("subject"))
        XCTAssertTrue(calls.cancelled.contains("targets"))
        XCTAssertEqual(calls.cancelled.filter { $0 == "peers" }.count, 4)
    }

    func testCreateAndAddOnlyFinishAfterTheChildReportsSuccess() throws {
        for open in ["create", available] {
            let calls = Calls()
            let runtime = try screen(calls)
            try XCTUnwrap(calls.updateTargets)(targets(limit: 10))
            _ = runtime.flush()
            try XCTUnwrap(calls.updatePeers)(peers([available, second]))
            try tap(open, in: runtime)
            XCTAssertEqual(calls.opened, [open])
            XCTAssertEqual(calls.results, [])

            try XCTUnwrap(calls.completion).send("linkFinished", [])
            let delivered = expectation(description: "Link completion delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            wait(for: [delivered], timeout: 1)
            XCTAssertEqual(calls.results, [[]])
            XCTAssertEqual(runtime.value(of: "targets"), targets(limit: 10))
        }
    }
}
