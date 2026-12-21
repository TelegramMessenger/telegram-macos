import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SuspiciousRevokeFlowTests: XCTestCase {
    private func document(_ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/passkeys.suspiciousrevoke.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    private func element(_ runtime: LoomRuntime, _ id: String) throws -> Element {
        _ = runtime.flush()
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match, id)
    }

    func testAcknowledgementRequiresTheFullCountdown() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var tick: ((Value) -> Void)?
        libraries.implementSource("time.tick") { args, _, update in
            XCTAssertEqual(args, [.int(1000), .int(5)])
            tick = update
            calls.append("start")
            return { calls.append("cancel") }
        }
        libraries.implementAction("ui.beep") { _, _ in calls.append("beep") }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.append("done")
        }
        let document = try document(libraries)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("app.login_prevented"))
        XCTAssertNil(document.meta["closeButton"])
        XCTAssertTrue(document.title.isEmpty)

        let environment = DefaultEnvironment(strings: [
            "NewSessionReview.Modal.Button.Timeout": "Got It (%@)",
            "NewSessionReview.Modal.Button": "Got It",
            "NewSessionReview.Modal.Text": "We have terminated the login attempt from %1$@, %2$@.",
        ])
        var runtime: LoomRuntime? = LoomRuntime(document: document, environment: environment,
                                                initialState: ["location": .string("Berlin, Germany"), "device": .string("Telegram Desktop")],
                                                libraries: libraries, trust: .app)
        runtime?.activateSources()
        func tap(elapsed: Int, label: String, enabled: Bool, opacity: CGFloat) throws {
            let screen = try XCTUnwrap(runtime)
            try XCTUnwrap(tick)(.int(elapsed))
            let button = try element(screen, "acknowledge")
            let title = try XCTUnwrap(button.children.first)
            XCTAssertEqual(title.style.text, label)
            XCTAssertEqual(title.style.opacity, enabled ? 1 : 0.5)
            XCTAssertEqual(button.style.disabled, !enabled)
            XCTAssertEqual(button.style.opacity, opacity, accuracy: 0.001)
            screen.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        }

        XCTAssertEqual(try element(XCTUnwrap(runtime), "details").style.text, "We have terminated the login attempt from Berlin, Germany, Telegram Desktop.")
        for elapsed in 0..<5 {
            try tap(elapsed: elapsed, label: "Got It (\(5 - elapsed))", enabled: false, opacity: 0.6)
        }
        XCTAssertTrue(try XCTUnwrap(runtime).handle("close"))
        XCTAssertEqual(calls, ["start", "beep"])

        try XCTUnwrap(tick)(.int(5))
        XCTAssertTrue(try XCTUnwrap(runtime).handle("close"))
        XCTAssertEqual(calls, ["start", "beep", "beep"])

        try tap(elapsed: 5, label: "Got It", enabled: true, opacity: 1)
        XCTAssertEqual(runtime?.value(of: "elapsed"), .int(5))
        XCTAssertEqual(calls, ["start", "beep", "beep", "done"])
        runtime = nil
        XCTAssertEqual(calls, ["start", "beep", "beep", "done", "cancel"])
    }

    private func frameInScreen(_ element: Element) -> CGRect {
        guard let parent = element.layoutParent else { return element.frame }
        let origin = frameInScreen(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func testNoticeUsesLegacyInsetsAndCentersTheHandInItsBadge() throws {
        let libraries = LoomTelegramLibraries.registry()
        let runtime = LoomRuntime(document: try document(libraries), libraries: libraries, trust: .app)
        for width: CGFloat in [280, 340] {
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 500))
            let warning = frameInScreen(try element(runtime, "warning"))
            let badgeElement = try element(runtime, "handBadge")
            let badge = frameInScreen(badgeElement)
            let hand = try element(runtime, "hand")
            let title = frameInScreen(try element(runtime, "title"))
            let details = frameInScreen(try element(runtime, "details"))
            let button = try element(runtime, "acknowledge")

            XCTAssertEqual(warning.minY, 20)
            XCTAssertEqual(badge, CGRect(x: (width - 80) / 2, y: warning.maxY + 20, width: 80, height: 80))
            XCTAssertTrue(hand.parent === badgeElement)
            XCTAssertEqual(hand.frame, CGRect(origin: .zero, size: badge.size).insetBy(dx: 5, dy: 5))
            XCTAssertEqual(hand.style.image, "lottie:hand_animation:once")
            XCTAssertNotNil(hand.style.foreground)
            XCTAssertEqual(title.minY, badge.maxY + 20)
            XCTAssertEqual(details.minY, title.maxY + 10)
            XCTAssertEqual(frameInScreen(button), CGRect(x: 20, y: details.maxY + 20, width: width - 40, height: 40))
            let label = try XCTUnwrap(button.children.first)
            XCTAssertEqual(label.frame.midY, (button.frame.height - button.style.padding.vertical) / 2, accuracy: 0.5)
        }
    }
}
