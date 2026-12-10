import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class DiscussionSetFlowTests: XCTestCase {
    func testLinkGroupButtonAndReturnEachReturnAcceptance() throws {
        var results: [Value] = []
        let button = try make { results.append($0) }
        XCTAssertEqual(button.document.meta["button"], .string("Discussion.Set.Modal.OK"))
        XCTAssertTrue(button.handle("primary"))
        XCTAssertEqual(results, [.bool(true)])

        let keyboard = try make { results.append($0) }
        let returnEvent = try XCTUnwrap(keyboard.document.meta["returnKey"]?.asString)
        XCTAssertEqual(returnEvent, "primary")
        XCTAssertTrue(keyboard.handle(returnEvent))
        XCTAssertEqual(results, [.bool(true), .bool(true)])
    }

    func testCancelClosesWithoutAcceptingAndEscapeAndOutsideClicksUseDefaultDismissal() throws {
        var results: [Value] = []
        let cancel = try make { results.append($0) }
        XCTAssertEqual(cancel.document.meta["cancelButton"], .string("Modal.Cancel"))
        XCTAssertTrue(cancel.handle("cancel"))
        XCTAssertEqual(results, [.bool(false)])

        let dismiss = try make { results.append($0) }
        XCTAssertTrue(dismiss.document.meta["closable"]?.isTruthy ?? true)
        XCTAssertFalse(dismiss.handle("close"))
        XCTAssertEqual(results, [.bool(false)])
    }

    func testVisibilitySelectsLocalizedWarningAndFormatsGroupBeforeChannel() throws {
        let cases: [(channelPublic: Bool, groupPublic: Bool, message: String)] = [
            (false, false, "**Design Workshop** for **Release Notes**\nPrivate group warning"),
            (true, false, "**Design Workshop** for **Release Notes**\nPrivate group warning"),
            (false, true, "**Design Workshop** for **Release Notes**\nPrivate channel warning"),
            (true, true, "**Design Workshop** for **Release Notes**")
        ]
        for configuration in cases {
            let runtime = try make(channelPublic: configuration.channelPublic, groupPublic: configuration.groupPublic) { _ in
                XCTFail("Displaying a confirmation must not complete it")
            }
            let message = try XCTUnwrap(elements(in: runtime).first { $0.style.id == "message" })
            XCTAssertEqual(message.style.text, configuration.message)
            XCTAssertEqual(message.style.markdown, "medium")
            XCTAssertEqual(message.style.textAlign, .center)
        }
    }

    func testModalUsesBothPeersWithOverlappingAvatarsAndNativeConfirmationChrome() throws {
        let runtime = try make { _ in XCTFail("Rendering must not complete the confirmation") }
        let meta = runtime.document.meta
        XCTAssertEqual(meta["presentation"], .string("modal"))
        XCTAssertEqual(meta["analytics"], .string("peer_info.discussion.confirmation"))
        XCTAssertEqual(meta["width"], .int(300))
        XCTAssertEqual(meta["header"], .bool(false))
        XCTAssertEqual(meta["border"], .bool(true))
        XCTAssertEqual(meta["single"], .bool(true))
        XCTAssertEqual(meta["buttonHeight"], .int(50))

        let avatars = elements(in: runtime).filter { $0.kind == .image }
        XCTAssertEqual(avatars.map { $0.style.image }, ["peer:100", "peer:200"])
        XCTAssertEqual(avatars.map { $0.style.margin?.leading }, [50, 2])
        XCTAssertEqual(avatars.map { $0.style.margin?.top }, [2, 2])
        XCTAssertEqual(avatars.map { $0.style.width }, [60, 60])
        XCTAssertEqual(avatars.map { $0.style.height }, [60, 60])
    }

    private func make(channelPublic: Bool = false, groupPublic: Bool = false, result: @escaping (Value) -> Void) throws -> LoomRuntime {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.discussion.set.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("ui.done") { args, _ in result(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let environment = DefaultEnvironment(strings: [
            "Discussion.Set.Modal.Text.ChannelPrivateGroup": "**%@** for **%@**\nPrivate group warning",
            "Discussion.Set.Modal.Text.PrivateChannelPublicGroup": "**%@** for **%@**\nPrivate channel warning",
            "Discussion.Set.Modal.Text.PublicChannelPublicGroup": "**%@** for **%@**"
        ])
        return LoomRuntime(document: document, environment: environment, initialState: [
            "channel": .record(["title": .string("Release Notes"), "avatar": .string("peer:100"), "addressName": channelPublic ? .string("release") : .null]),
            "group": .record(["title": .string("Design Workshop"), "avatar": .string("peer:200"), "addressName": groupPublic ? .string("design") : .null])
        ], libraries: libraries, trust: .app)
    }

    private func elements(in runtime: LoomRuntime) -> [Element] {
        var elements: [Element] = []
        runtime.root.forEachDescendant { elements.append($0) }
        return elements
    }
}
