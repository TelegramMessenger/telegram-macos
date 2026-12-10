import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class JoinVoiceChatFlowTests: XCTestCase {
    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            ([key] + args.map(\.text)).joined(separator: ":")
        }
    }

    private func make(title: String = "Lab Group", participants: Int = 3, done: @escaping ([Value]) -> Void = { _ in }) throws -> (Document, LoomRuntime) {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let path = directory.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.joinvoicechat.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in done(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: Localization(), libraries: libraries, trust: .app)
        runtime.set("peer", .record(["title": .string(title)]))
        runtime.set("participants", .int(participants))
        _ = runtime.flush()
        return (document, runtime)
    }

    private func allElements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap { allElements($0) }
    }

    func testMeta() throws {
        let (document, _) = try make()
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Chat.VoiceChat.JoinLink.OK"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["headerContentInset"], .int(56))
        XCTAssertEqual(document.meta["analytics"], .string("group_call.invitation"))
    }

    func testAvatarAndTitleWithParticipants() throws {
        for count in [0, 1, 25] {
            let (_, runtime) = try make(title: "Weekly Sync", participants: count)
            let elements = allElements(runtime.root)
            XCTAssertEqual(elements.filter { $0.kind == .image }.map { $0.style.image }, ["joinVoiceChat:avatar"])
            let block = try XCTUnwrap(elements.first { $0.style.id == "title" })
            XCTAssertEqual(allElements(block).filter { $0.kind == .text }.map { $0.style.text }, ["Weekly Sync", "Chat.VoiceChat.JoinLink.Participants_other:\(count)"])
        }
    }

    func testInviteAvatarKeepsLegacyInsetForShortAndWrappedTitles() throws {
        for title in ["Weekly Sync", "Design and Engineering Video Coordination"] {
            let (_, runtime) = try make(title: title)
            let layout = LayoutEngine(measurer: FixedMeasurer())
            layout.scale = 2
            layout.layout(runtime.root, in: CGSize(width: 280, height: 250))
            let avatar = try XCTUnwrap(allElements(runtime.root).first { $0.style.id == "avatar" })
            var minY: CGFloat = 0
            var current: Element? = avatar
            while let element = current {
                if !element.kind.isTransparent {
                    minY += element.frame.minY
                }
                current = element.parent
            }
            XCTAssertEqual(minY, 20)
            XCTAssertEqual(avatar.frame.size, CGSize(width: 70, height: 70))
        }
    }

    func testJoinHandsBackOnceThenIgnoresRepeats() throws {
        var results: [[Value]] = []
        let (_, runtime) = try make { results.append($0) }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(results, [[.bool(true)]])
    }

    func testOpeningDoesNotJoin() throws {
        var results: [[Value]] = []
        _ = try make { results.append($0) }
        XCTAssertTrue(results.isEmpty)
    }
}
