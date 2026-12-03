import XCTest
@testable import LockdownMode
@testable import LocalAgent

final class LockdownMiniAppDispatchTests: LocalAgentTestCase {
    private func withDefaults(_ test: () -> Void) {
        let suite = "LockdownMiniAppDispatchTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.allow, for: .assistant)
        test()
    }

    private func page(_ kind: String) -> LocalAgentMiniApp {
        return LocalAgentMiniApp(id: 1, kind: kind, title: "Page", url: "https://example.com", bot: kind == "mini_app" ? "bot" : nil, mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: true)
    }

    private func error(_ result: Result<Any, LocalAgentActionError>) -> LocalAgentActionError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    func testNeverStopsBotAndGameBeforeReadingOrProbingWithoutBlockingOrdinaryPages() {
        withDefaults {
            LockdownMode.setRule(.never, for: .miniApps)
            for kind in ["mini_app", "game", "website", "instant_view"] {
                let environment = FakeEnvironment()
                environment.miniAppPages = [page(kind)]
                let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: true) })
                let result = dispatcher.perform(action: "mini_app_read", params: [:])
                if kind == "mini_app" || kind == "game" {
                    XCTAssertEqual(error(result), .lockdown("miniApps"))
                    XCTAssertEqual(error(dispatcher.perform(action: "mini_app_click", params: ["ref": 1])), .lockdown("miniApps"))
                    XCTAssertTrue(environment.miniAppScriptRequests.isEmpty)
                } else {
                    XCTAssertNil(error(result))
                }
                XCTAssertTrue(environment.confirmations.isEmpty)
            }
        }
    }

    func testDefaultAskPreservesScriptsAndQuietReadsWithoutCategoryPrompts() {
        withDefaults {
            XCTAssertEqual(LockdownMode.rule(for: .miniApps), .ask)
            let environment = FakeEnvironment()
            environment.miniAppPages = [page("mini_app")]
            var events: [String] = []
            environment.onConfirm = { events.append("confirm") }
            environment.onMiniAppScript = { events.append("script") }
            let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: true) })
            XCTAssertNil(error(dispatcher.perform(action: "mini_app_click", params: ["ref": 1])))
            XCTAssertEqual(events, ["script", "script"])
            XCTAssertTrue(environment.confirmations.isEmpty)
            events.removeAll()
            XCTAssertNil(error(dispatcher.perform(action: "mini_app_read", params: ["_quiet": true])))
            XCTAssertEqual(events, ["script"])
        }
    }

    func testOffPreservesScriptsEvenWithStoredNever() {
        withDefaults {
            LockdownMode.setRule(.never, for: .miniApps)
            LockdownMode.isEnabled = false
            let environment = FakeEnvironment()
            environment.miniAppPages = [page("mini_app")]
            let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: true) })
            XCTAssertNil(error(dispatcher.perform(action: "mini_app_click", params: ["ref": 1])))
            XCTAssertEqual(environment.miniAppScriptRequests, [LocalAgentMiniAppScript.label, LocalAgentMiniAppScript.click])
            XCTAssertTrue(environment.confirmations.isEmpty)
        }
    }

    func testNeverChosenAfterAButtonPressPreventsTheAutomaticSnapshot() {
        withDefaults {
            LockdownMode.setRule(.ask, for: .miniApps)
            let environment = FakeEnvironment()
            environment.miniAppPages = [page("mini_app")]
            environment.onMiniAppPress = { LockdownMode.setRule(.never, for: .miniApps) }
            let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(fullAccess: true) })
            XCTAssertNil(error(dispatcher.perform(action: "mini_app_button", params: ["button": "back", "wait_ms": 0])))
            XCTAssertTrue(environment.miniAppScriptRequests.isEmpty)
        }
    }

    func testNeverChosenDuringConfirmationStopsThePendingScript() {
        withDefaults {
            LockdownMode.setRule(.ask, for: .miniApps)
            let environment = FakeEnvironment()
            environment.miniAppPages = [page("mini_app")]
            environment.onConfirm = { LockdownMode.setRule(.never, for: .miniApps) }
            let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions(actions: ["mini_app_click": .confirm]) })
            XCTAssertEqual(error(dispatcher.perform(action: "mini_app_click", params: ["ref": 1])), .lockdown("miniApps"))
            XCTAssertEqual(environment.miniAppScriptRequests, [LocalAgentMiniAppScript.label])
        }
    }
}
