import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class WebbotEmojiSetFlowTests: XCTestCase {
    private final class PreviewMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(120, maxWidth), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize {
            CGSize(width: 18, height: 18)
        }
    }

    private final class Flow {
        var calls: [String] = []
        var results: [[Value]] = []
        var publish: ((Value) -> Void)?
        var onDone: (() -> Void)?
    }

    private func makeRuntime(_ flow: Flow) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.emojiset.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("webApp.emojiStatusPreview") { args, _, update in
            XCTAssertTrue(args.isEmpty)
            flow.calls.append("subscribe")
            flow.publish = update
            return {
                flow.calls.append("unsubscribe")
                flow.publish = nil
            }
        }
        libraries.implementAction("ui.done") { args, _ in
            flow.calls.append("done")
            flow.results.append(args)
            flow.onDone?()
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let compiled = try LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries)
        let document = try Document(data: XCTUnwrap(compiled.binary))
        XCTAssertEqual(document.meta["analytics"], .string("bot.mini_app.emoji_status_request"))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Webapp.SetEmoji.Confirm"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))

        let localization = DefaultEnvironment(strings: [
            "Webapp.SetEmoji.Header": "Set Emoji Status",
            "Webapp.SetEmoji.Info": "Do you want to set this emoji status suggested by %@?",
            "VoiceOver.Common.Close": "Close",
        ])
        let runtime = LoomRuntime(document: document, environment: localization, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func preview(hasProfile: Bool = true) -> Value {
        .record([
            "bot": .record(["user": .record(["firstName": .string("Example"), "lastName": .string("Bot")])]),
            "emojiFileId": .int(42),
            "account": hasProfile ? .record(["user": .record(["firstName": .string("Sam")])]) : .null,
        ])
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        func collect(_ element: Element) -> [Element] {
            [element] + element.children.flatMap(collect)
        }
        return collect(runtime.root)
    }

    func testShowsTheSuggestionAndAccountBadgeAndConfirmsOnce() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        let data = preview()
        try XCTUnwrap(flow.publish)(data)
        let views = elements(runtime)
        let heading = try XCTUnwrap(views.first { $0.style.id == "heading" })
        let explanation = try XCTUnwrap(views.first { $0.style.id == "explanation" })
        let badge = try XCTUnwrap(views.first { $0.style.id == "account-badge" })
        let avatar = try XCTUnwrap(views.first { $0.style.id == "avatar" })
        let badgeEmoji = try XCTUnwrap(views.first { $0.style.id == "badge-emoji" })
        let largeEmoji = try XCTUnwrap(views.first { $0.kind == .media && $0 !== badgeEmoji })
        let copy = "Do you want to set this emoji status suggested by Example Bot?"
        XCTAssertEqual(heading.style.text, "Set Emoji Status")
        XCTAssertEqual(explanation.style.text, copy)
        XCTAssertEqual(explanation.style.markdown, "medium")
        XCTAssertEqual(avatar.style.image, "emojiStatusPreview:avatar")
        XCTAssertTrue(badge.children.contains { $0.style.text == "Sam" })
        XCTAssertEqual([largeEmoji.style.image, badgeEmoji.style.image], ["emoji:42", "emoji:42"])

        let layout = LayoutEngine(measurer: PreviewMeasurer())
        layout.layout(runtime.root, in: CGSize(width: 340, height: 300))
        XCTAssertEqual(largeEmoji.frame.size, CGSize(width: 100, height: 100))
        XCTAssertEqual(avatar.frame.size, CGSize(width: 20, height: 20))
        XCTAssertEqual(badgeEmoji.frame.size, CGSize(width: 18, height: 18))
        XCTAssertEqual(badgeEmoji.frame.minY, avatar.frame.minY + 1)

        flow.onDone = { [weak runtime] in _ = runtime?.handle("close") }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["subscribe", "done"])
        XCTAssertEqual(flow.results, [[.bool(true)]])
        XCTAssertEqual(runtime.value(of: "result"), .bool(true))
        XCTAssertEqual(runtime.value(of: "preview"), data)
    }

    func testGlassCloseButtonDeclinesExactlyOnce() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        try XCTUnwrap(flow.publish)(preview())
        let dismiss = try XCTUnwrap(elements(runtime).first { $0.style.id == "dismiss" })
        XCTAssertEqual(dismiss.style.accessibilityLabel, "Close")
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(flow.calls, ["subscribe", "done"])
        XCTAssertEqual(flow.results, [[.bool(false)]])
        XCTAssertEqual(runtime.value(of: "result"), .bool(false))
    }

    func testMissingAccountProfileKeepsThePreviewAndSystemCloseDeclines() throws {
        let flow = Flow()
        let runtime = try makeRuntime(flow)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(flow.results.isEmpty)

        let data = preview(hasProfile: false)
        try XCTUnwrap(flow.publish)(data)
        let views = elements(runtime)
        XCTAssertEqual(views.filter { $0.kind == .media }.map { $0.style.image }, ["emoji:42"])
        XCTAssertFalse(views.contains { $0.style.id == "account-badge" })
        XCTAssertTrue(runtime.handle("close"))
        runtime.stopSources()
        XCTAssertEqual(flow.calls, ["subscribe", "done", "unsubscribe"])
        XCTAssertEqual(flow.results, [[.bool(false)]])
        XCTAssertEqual(runtime.value(of: "preview"), data)
        XCTAssertEqual(runtime.value(of: "result"), .bool(false))
    }
}
