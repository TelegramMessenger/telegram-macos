import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class PersonalChannelFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.personalchannel.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func channel(_ id: String, _ title: String, _ subscribers: Int?) -> Value {
        .record(["id": .string(id), "title": .string(title), "avatar": .string("peer:" + id), "subscribers": subscribers.map { .int($0) } ?? .null])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("account.personalChannels") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("account.setPersonalChannel") { args, _ in calls("set:" + args[0].text) }
        libraries.implementAction("navigate.createChannel") { _, _ in calls("create") }
        libraries.implementAction("ui.toast") { args, _ in calls("toast:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls("done") }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "account.personalChannels needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["subtitle"]?.asString, "PersonalChannel.Info")
        XCTAssertEqual(doc.meta["analytics"]?.asString, "settings.account.personal_channel")
        XCTAssertEqual(doc.meta["ready"]?.asString, "data")
        let environment = DefaultEnvironment(strings: [
            "Peer.Status.Subscribers_other": "%d subscribers",
            "Peer.Status.channel": "channel",
            "PersonalChannel.Hide": "Hide Channel",
            "PersonalChannel.Tooltip.Updated": "Personal Channel Updated",
            "PersonalChannel.Empty": "You don't have public channels. [Create >]()",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    func testSelectedChannelComesFirstWithHideRowAndPickingSetsTheChannel() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        XCTAssertTrue(find(runtime) { $0.kind == .text }.isEmpty, "nothing before the list loads")

        push(.record(["ready": .bool(true), "selected": .string("202"), "channels": .list([channel("101", "Alpha", 1234567), channel("202", "Beta", 5), channel("303", "Gamma", nil)])]))
        let grouping = NumberFormatter()
        grouping.locale = Locale.current
        grouping.numberStyle = .decimal
        let alphaCount = try XCTUnwrap(grouping.string(from: 1234567))
        XCTAssertEqual(find(runtime) { $0.kind == .text }.map { $0.style.text }, ["Hide Channel", "Beta", "5 subscribers", "Alpha", "\(alphaCount) subscribers", "Gamma", "channel"])
        XCTAssertEqual(find(runtime) { $0.kind == .image && $0.style.image.hasPrefix("peer:") }.map { $0.style.image }, ["peer:202", "peer:101", "peer:303"])
        XCTAssertEqual(find(runtime) { $0.kind == .image && $0.style.image == "icon.peerCheck" }.count, 1)

        let alpha = try XCTUnwrap(find(runtime) { $0.style.id == "101" }.first)
        runtime.perform(action: try XCTUnwrap(alpha.style.onTap), on: alpha)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["set:101", "toast:Personal Channel Updated", "done"])

        calls = []
        let hide = try XCTUnwrap(find(runtime) { $0.style.id == "hide" }.first)
        runtime.perform(action: try XCTUnwrap(hide.style.onTap), on: hide)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["set:", "toast:Personal Channel Updated", "done"])
    }

    func testNoChannelsShowsTheEmptyStateWhoseLinkCreatesAChannel() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(.record(["ready": .bool(true), "selected": .string(""), "channels": .list([])]))
        XCTAssertTrue(find(runtime) { $0.style.id == "hide" }.isEmpty)
        XCTAssertEqual(find(runtime) { $0.kind == .media }.map { $0.style.text }.count, 1)
        let text = try XCTUnwrap(find(runtime) { $0.style.onLink != nil }.first)
        runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls, ["create", "done"])
    }
}
