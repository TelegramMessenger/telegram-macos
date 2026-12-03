import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelIntroFlowTests: XCTestCase {
    func testMetaKeepsTitleCreateButtonAnalyticsAndLeavesTheStackAfterThePush() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.document.title, "Telegram.ChannelIntroViewController")
        XCTAssertEqual(flow.runtime.document.meta["done"], .string("Channel.Create"))
        XCTAssertEqual(flow.runtime.document.meta["analytics"], .string("create.channel.intro"))
        XCTAssertEqual(flow.runtime.document.meta["removeAfterDisappear"], .bool(true))
    }

    func testShowsTheIconHeaderDescriptionAndCreateButton() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.elements.filter { $0.kind == .image }.map(\.style.image), ["icon.channelIntro"])
        let texts = flow.elements.filter { $0.kind == .text }.compactMap(\.style.text)
        XCTAssertTrue(texts.contains("Localized Channel.IntroDescriptionHeader"))
        XCTAssertTrue(texts.contains("Localized Channel.IntroDescription"))
        XCTAssertTrue(texts.contains("Localized Channel.Intro.CreateChannel"))
    }

    func testCreateButtonAndDoneBothContinueAndKeepThePageOpen() throws {
        let flow = try Flow()
        try flow.tapCreate()
        XCTAssertTrue(flow.runtime.handle("done"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls.next, 2)
        XCTAssertTrue(flow.calls.unexpectedActions.isEmpty)
    }

    private final class Flow {
        final class Calls {
            var next = 0
            var unexpectedActions: [String] = []
        }

        let runtime: LoomRuntime
        let calls = Calls()

        init() throws {
            var packages = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { packages.deleteLastPathComponent() }
            let file = packages.appendingPathComponent("ComposeUI/Sources/ComposeUI/Loom/compose.channel_intro.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            let calls = self.calls
            libraries.implementAction("channelIntro.next") { _, _ in calls.next += 1 }
            for action in ["ui.done", "ui.alert", "ui.push", "navigate.back"] {
                libraries.implementAction(action) { _, _ in calls.unexpectedActions.append(action) }
            }
            let localization = DefaultEnvironment(strings: [
                "Channel.IntroDescriptionHeader": "Localized Channel.IntroDescriptionHeader",
                "Channel.IntroDescription": "Localized Channel.IntroDescription",
                "Channel.Intro.CreateChannel": "Localized Channel.Intro.CreateChannel"
            ])
            runtime = LoomRuntime(document: document, environment: localization, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func tapCreate() throws {
            let button = try XCTUnwrap(elements.first { $0.style.id == "create" })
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
