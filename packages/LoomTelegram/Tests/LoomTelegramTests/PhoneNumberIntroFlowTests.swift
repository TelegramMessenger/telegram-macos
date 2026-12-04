import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PhoneNumberIntroFlowTests: XCTestCase {
    func testLoadingOwnPeerKeepsTitleEmptyAndNextAvailableUntilFormattedNumberArrives() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.calls.sourceArguments, [[]])
        XCTAssertEqual(flow.runtime.document.meta["ready"], .string("ready"))
        XCTAssertEqual(flow.runtime.document.meta["analytics"], .string("settings.account.phone_number"))
        XCTAssertEqual(flow.runtime.value(of: "ready"), .bool(false))
        XCTAssertEqual(flow.runtime.value(of: "title"), .string(""))
        XCTAssertNotNil(flow.elements.first { $0.style.id == "next" }?.style.onTap)

        flow.receive(peer: .record(["formattedPhone": "+1 415 555 0100"]))
        XCTAssertEqual(flow.runtime.value(of: "ready"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "title"), .string("+1 415 555 0100"))
        XCTAssertTrue(flow.calls.infoArguments.isEmpty)
    }

    func testLoadedPeerWithoutPhoneCompletesReadinessWithAnEmptyTitle() throws {
        let flow = try Flow()
        flow.receive(peer: .record(["formattedPhone": .null]))
        XCTAssertEqual(flow.runtime.value(of: "ready"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "title"), .string(""))
        XCTAssertTrue(flow.calls.infoArguments.isEmpty)
    }

    func testNextShowsOnlyTheLocalizedMobileAlertAndKeepsThePageOpen() throws {
        let flow = try Flow()
        flow.receive(peer: .record(["formattedPhone": "+1 415 555 0100"]), stickerAvailable: true)
        try flow.tapNext()
        try flow.tapNext()

        let message = Value.string("Localized ChangePhone.UseMobile")
        XCTAssertEqual(flow.calls.infoArguments, [[message], [message]])
        XCTAssertTrue(flow.calls.unexpectedActions.isEmpty)
        XCTAssertEqual(flow.runtime.value(of: "ready"), .bool(true))
        XCTAssertEqual(flow.runtime.value(of: "title"), .string("+1 415 555 0100"))
        XCTAssertEqual(flow.calls.sourceArguments, [[]])
    }

    func testDescriptionAndNextAreLocalizedAndOnlyAvailableAnimationTakesSpace() throws {
        let flow = try Flow()
        XCTAssertTrue(flow.elements.contains { $0.kind == .text && $0.style.text == "Localized ChangePhoneNumber.Intro.Description" })
        XCTAssertTrue(flow.elements.contains { $0.kind == .text && $0.style.text == "Localized Navigation.Next" })
        XCTAssertFalse(flow.elements.contains { $0.kind == .media })

        flow.receive(peer: .null, showsSticker: false, stickerAvailable: true)
        XCTAssertFalse(flow.elements.contains { $0.kind == .media })

        flow.receive(peer: .null, stickerAvailable: true)
        XCTAssertEqual(flow.runtime.value(of: "ready"), .bool(false))
        XCTAssertEqual(flow.elements.filter { $0.kind == .media }.map(\.style.image), ["lottie:change_sim"])

        flow.receive(peer: .record(["formattedPhone": "+1 415 555 0100"]), stickerAvailable: true)
        XCTAssertEqual(flow.elements.filter { $0.kind == .media }.map(\.style.image), ["lottie:change_sim"])
    }

    func testClosingDisposesThePeerLoad() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.activeSubscriptions, 1)
        flow.runtime.stopSources()
        XCTAssertEqual(flow.runtime.activeSubscriptions, 0)
        XCTAssertEqual(flow.calls.sourceDisposals, 1)
    }

    private final class Flow {
        final class Calls {
            var update: ((Value) -> Void)?
            var sourceArguments: [[Value]] = []
            var sourceDisposals = 0
            var infoArguments: [[Value]] = []
            var unexpectedActions: [String] = []
        }

        let runtime: LoomRuntime
        let calls: Calls
        private let localization = DefaultEnvironment(strings: [
            "ChangePhone.UseMobile": "Localized ChangePhone.UseMobile",
            "ChangePhoneNumber.Intro.Description": "Localized ChangePhoneNumber.Intro.Description",
            "Navigation.Next": "Localized Navigation.Next"
        ])

        init() throws {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let file = packages.appendingPathComponent("ChangePhoneNumberUI/Sources/ChangePhoneNumberUI/Loom/settings.phone.intro.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let calls = Calls()
            self.calls = calls
            libraries.implementSource("changePhoneIntro.state") { args, _, update in
                calls.sourceArguments.append(args)
                calls.update = update
                return { calls.sourceDisposals += 1 }
            }
            libraries.implementAction("ui.info") { args, _ in calls.infoArguments.append(args) }
            for action in ["ui.alert", "ui.confirm", "ui.done", "ui.closeModals", "ui.push", "navigate.changePhone"] {
                libraries.implementAction(action) { _, _ in calls.unexpectedActions.append(action) }
            }
            runtime = LoomRuntime(document: document, environment: localization, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func receive(peer: Value, showsSticker: Bool = true, stickerAvailable: Bool = false) {
            calls.update?(.record([
                "peer": peer,
                "showsSticker": .bool(showsSticker),
                "stickerAvailable": .bool(stickerAvailable)
            ]))
            _ = runtime.flush()
        }

        func tapNext() throws {
            let button = try XCTUnwrap(elements.first { $0.style.id == "next" })
            runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
            _ = runtime.flush()
        }

        var elements: [Element] {
            var result: [Element] = []
            func visit(_ element: Element) {
                result.append(element)
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return result
        }
    }
}
