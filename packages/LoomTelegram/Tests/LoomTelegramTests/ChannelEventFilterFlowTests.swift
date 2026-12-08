import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChannelEventFilterFlowTests: XCTestCase {
    func testGroupCheckAndDisclosureAreSeparate() throws {
        let (runtime, result) = try screen(channel: false)
        try tap("members", runtime)
        XCTAssertEqual(runtime.value(of: "expanded"), ["members"])
        XCTAssertNotNil(element("restrictions", runtime))
        XCTAssertEqual(runtime.value(of: "events")?.asList?.count, 11)

        try tap("members.check", runtime)
        XCTAssertEqual(runtime.value(of: "events")?.asList?.count, 7)
        XCTAssertEqual(runtime.value(of: "expanded"), ["members"])
        try tap("newAdmins", runtime)
        XCTAssertEqual(runtime.value(of: "events")?.asList?.count, 8)
        try tap("members.check", runtime)
        XCTAssertEqual(runtime.value(of: "events")?.asList?.count, 11)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(result.values.count, 1)
    }

    func testChannelChoicesAndReturnedAdminExclusions() throws {
        let (runtime, result) = try screen(channel: true, initial: ["expanded": ["admins"], "excludedAdmins": ["101"]])
        XCTAssertNotNil(element("101", runtime))
        XCTAssertNotNil(element("102", runtime))
        try tap("101", runtime)
        XCTAssertEqual(runtime.value(of: "excludedAdmins"), [])
        try tap("admins.check", runtime)
        XCTAssertEqual(runtime.value(of: "excludedAdmins"), ["101", "102"])
        try tap("102", runtime)
        XCTAssertEqual(runtime.value(of: "excludedAdmins"), ["101"])
        XCTAssertEqual(runtime.value(of: "expanded"), ["admins"])

        try tap("members", runtime)
        XCTAssertNil(element("restrictions", runtime))
        XCTAssertNotNil(element("newMembers", runtime))
        try tap("settings", runtime)
        XCTAssertNil(element("invites", runtime))
        XCTAssertTrue(runtime.handle("primary"))
        let value = try XCTUnwrap(result.values.first)
        guard case let .record(record) = value else { return XCTFail("Expected the filter result") }
        XCTAssertEqual(record["allAdmins"], ["101", "102"])
        XCTAssertEqual(record["excludedAdmins"], ["101"])
        XCTAssertEqual(record["expanded"], ["admins", "members", "settings"])
        XCTAssertEqual(record["events"]?.asList?.count, 11)
    }

    func testLateBotReplacesTheMatchingAdminAndKeepsItsExclusion() throws {
        let (runtime, result) = try screen(channel: false, initial: ["expanded": ["admins"]])
        try tap("102", runtime)

        let bot: Value = ["id": "102", "title": "Anti-spam bot", "role": "member"]
        result.updateBot?(bot)
        _ = runtime.flush()

        XCTAssertEqual(runtime.value(of: "excludedAdmins"), ["102"])
        XCTAssertTrue(runtime.handle("primary"))
        let value = try XCTUnwrap(result.values.first)
        guard case let .record(record) = value else { return XCTFail("Expected the filter result") }
        XCTAssertEqual(record["allAdmins"], ["102", "101"])
        XCTAssertEqual(record["excludedAdmins"], ["102"])
    }

    private final class Result {
        var values: [Value] = []
        var updateBot: ((Value) -> Void)?
    }

    private func screen(channel: Bool, initial: [String: Value] = [:]) throws -> (LoomRuntime, Result) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../ChannelAdminUI/Sources/ChannelAdminUI/Loom/channel.eventfilter.loom")
        let libraries = LoomTelegramLibraries.registry()
        let ids: [Value] = ["101", "102"]
        let result = Result()
        libraries.implementSource("recentActions.admins") { [weak result] _, _, update in
            let admins: [Value] = ids.map { id in ["id": id, "title": .string("Admin " + id.text), "role": id == "101" ? "creator" : "member"] }
            let publish: (Value) -> Void = { bot in
                update(["ready": true, "channel": .bool(channel), "admins": .list(admins), "antiSpamBot": bot])
            }
            result?.updateBot = publish
            publish(.null)
            return {}
        }
        libraries.implementAction("ui.done") { args, _ in result.values.append(args[0]) }
        let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.title, "ChannelAdmins.RecentActions")
        XCTAssertEqual(document.meta["analytics"], "peer_info.recent_actions.event_types")
        XCTAssertEqual(document.meta["button"], "Modal.Done")
        XCTAssertNotNil(libraries.violation(document, trust: .user))
        let runtime = LoomRuntime(document: document, initialState: initial, libraries: libraries, trust: .app)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(result.values.isEmpty)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, result)
    }

    private func element(_ id: String, _ runtime: LoomRuntime) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, _ runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(element(id, runtime))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }
}
