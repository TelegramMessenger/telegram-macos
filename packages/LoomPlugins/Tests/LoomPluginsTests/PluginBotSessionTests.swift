import Foundation
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginBotSessionTests: PluginBotTestCase {
    private func session(grants: Set<String>, transport: LoomPluginBotTransport?) throws -> (LoomPluginRegistry, any LoomPageView) {
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files(bot: bot)), consent: grants)
        runtime.botTransport = transport
        let session = try runtime.open(.settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return (runtime.registry, view)
    }

    private func failureType(_ view: any LoomPageView) -> String? {
        guard case let .record(fields)? = view.runtime.value(of: "failure") else { return nil }
        return fields["type"]?.asString
    }

    func testDocumentsNeedABotAndTheGrant() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(bot: bot)))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(bot: nil, grants: [])), "bot.call without a bot is refused")
        let (registry, view) = try session(grants: [], transport: nil)
        XCTAssertTrue(view.dispatch("hello"))
        waitFor { view.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(view), "DENIED")
        XCTAssertEqual(view.runtime.value(of: "answer"), .null)
        XCTAssertTrue(registry.journal("org.example.farm").contains { !$0.allowed && $0.operation == "bot.call" })

        let (_, grantedView) = try session(grants: ["bot.call"], transport: nil)
        XCTAssertTrue(grantedView.dispatch("hello"))
        waitFor { grantedView.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(grantedView), "NETWORK")
    }
}
