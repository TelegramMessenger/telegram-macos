import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginBotSessionTests: PluginBotTestCase {
    private typealias JSON = [String: Any]
    private func pump(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }

    private func session(grants: Set<String>, transport: LoomPluginBotTransport?) throws -> (LoomPluginRegistry, LoomView) {
        let runtime = try pluginTestRuntime(directoryPrefix: "loom-plugin-bot-", files: files(bot: bot), consent: grants)
        runtime.botTransport = transport
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        addTeardownBlock { _ = runtime; session.cancel() }
        return (runtime.registry, view)
    }

    private func failureType(_ view: LoomView) -> String? {
        guard case let .record(fields)? = view.runtime.value(of: "failure") else { return nil }
        return fields["type"]?.asString
    }

    func testDocumentsNeedABotAndTheGrant() throws {
        XCTAssertNoThrow(try LoomPluginPackage(files: files(bot: bot)))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(bot: nil, grants: [])), "bot.call without a bot is refused")
        let (registry, view) = try session(grants: [], transport: nil)
        XCTAssertTrue(view.handle("hello"))
        pump { view.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(view), "DENIED")
        XCTAssertEqual(view.runtime.value(of: "answer"), .null)
        XCTAssertTrue(registry.journal("org.example.farm").contains { !$0.allowed && $0.operation == "bot.call" })

        let (_, grantedView) = try session(grants: ["bot.call"], transport: nil)
        XCTAssertTrue(grantedView.handle("hello"))
        pump { grantedView.runtime.value(of: "failure") != .null }
        XCTAssertEqual(failureType(grantedView), "NETWORK")
    }
}
