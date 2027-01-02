import XCTest
@testable import LoomCore
import LoomTelegram

final class SuspiciousRevokeFlowTests: XCTestCase {
    private func document(_ libraries: LoomLibraries) throws -> Document {
        let file = featureLoomFile("SettingsUI/Sources/SettingsUI/Loom/passkeys.suspiciousrevoke.loom")
        return try Document(data: compileFeatureLoom(file, libraries: libraries).encoded())
    }

    private func element(_ runtime: LoomRustSession, _ id: String) throws -> Element {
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
        var runtime: LoomRustSession? = LoomRustSession(document: document, environment: environment,
                                                initialState: ["elapsed": 0, "location": .string("Berlin, Germany"), "device": .string("Telegram Desktop")],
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
}
