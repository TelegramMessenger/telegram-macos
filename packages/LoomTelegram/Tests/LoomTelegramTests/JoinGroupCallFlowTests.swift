import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class JoinGroupCallFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header: Group Call, the invited text, and the joined names (none, one, two, or two and N others) with up to three avatars",
        "the avatars are a 35 pt stack 15 pt apart; every avatar after the first is cut where it meets the previous one (AvatarContentView inset 15)",
        "the glass close button closes without joining",
        "Join (GroupCall.Join.Title, and Return) requests or joins the conference call once and closes; a failure shows the error alert (in the join library action)",
        "analytics group_call.conference_invitation",
    ]

    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            ([key] + args.map(\.text)).joined(separator: ":")
        }
    }

    private func make(names: [String], hasInviter: Bool = true, environment: LoomEnvironment = Localization(), action: @escaping (String) -> Void = { _ in }) throws -> LoomRuntime {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let path = directory.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.joinconference.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("calls.joinConference") { _, _ in action("join") }
        libraries.implementAction("ui.done") { _, _ in action("close") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("group_call.conference_invitation"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let runtime = LoomRuntime(document: document, environment: environment, libraries: libraries, trust: .app)
        runtime.set("hasInviter", .bool(hasInviter))
        runtime.set("names", .list(names.map(Value.string)))
        runtime.set("avatars", .list(names.prefix(3).enumerated().map { .string($0.offset == 0 ? "peer:\($0.offset)" : "peerStack:15:\($0.offset)") }))
        _ = runtime.flush()
        return runtime
    }

    private func allElements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap { allElements($0) }
    }

    func testParticipantNamesAndAvatarPresence() throws {
        for (names, expected) in [
            ([], "GroupCall.Join.None"),
            (["Ada"], "GroupCall.Join.Single:Ada"),
            (["Ada", "Bea"], "GroupCall.Join.Double:Ada:Bea"),
            (["Ada", "Bea", "Cam"], "GroupCall.Join.Multiple:Ada:Bea:GroupCall.Join.Multiple.Others_other:1"),
            (["Ada", "Bea", "Cam", "Dan"], "GroupCall.Join.Multiple:Ada:Bea:GroupCall.Join.Multiple.Others_other:2"),
        ] {
            let runtime = try make(names: names)
            let elements = allElements(runtime.root)
            XCTAssertTrue(elements.contains { $0.style.text == expected })
            XCTAssertFalse(elements.contains { $0.kind == .media })
            let avatars = elements.filter { $0.kind == .image && $0.style.image.hasPrefix("peer") }
            XCTAssertEqual(avatars.map(\.style.image), names.prefix(3).enumerated().map { $0.offset == 0 ? "peer:\($0.offset)" : "peerStack:15:\($0.offset)" })
            XCTAssertEqual(avatars.map(\.style.offsetX), (0..<min(names.count, 3)).map { CGFloat($0 * 15) })
            XCTAssertTrue(avatars.allSatisfy { $0.style.width == 35 && $0.style.height == 35 })
            if let stack = elements.first(where: { $0.style.id == "avatars" }) {
                XCTAssertEqual(stack.style.width, CGFloat(35 + (min(names.count, 3) - 1) * 15))
            } else {
                XCTAssertTrue(names.isEmpty)
            }
        }
        let runtime = try make(names: ["Ada"], hasInviter: false)
        XCTAssertFalse(allElements(runtime.root).contains { $0.kind == .text || $0.kind == .media || $0.kind == .image && $0.style.image.hasPrefix("peer") })
    }

    func testInvitationTextForEachParticipantCount() throws {
        let environment = try englishFlowEnvironment()
        for (names, expected) in [
            ([], "No one has joined this call yet."),
            (["Ada"], "**Ada** already joined this call."),
            (["Ada", "Bea"], "**Ada** and **Bea** already joined this call."),
            (["Ada", "Bea", "Cam", "Dan"], "**Ada**, **Bea** and 2 others already joined this call."),
        ] {
            let runtime = try make(names: names, environment: environment)
            XCTAssertEqual(runtime.renderedTexts(), ["Group Call", "You are invited to join a group call.", expected])
        }
    }

    func testCloseDoesNotJoin() throws {
        var actions: [String] = []
        let runtime = try make(names: []) { actions.append($0) }
        let closeButton = try XCTUnwrap(allElements(runtime.root).first { $0.style.id == "close" })
        runtime.perform(action: try XCTUnwrap(closeButton.style.onTap), on: closeButton)
        XCTAssertEqual(actions, ["close"])
    }

    func testJoinRunsOnceAndFollowsWithDismissal() throws {
        var actions: [String] = []
        let runtime = try make(names: []) { actions.append($0) }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(actions, ["join", "close"])
    }
}
