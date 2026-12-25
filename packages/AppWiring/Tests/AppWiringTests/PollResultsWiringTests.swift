import AppWiring
import PollResultsUI
import XCTest

final class PollResultsWiringTests: XCTestCase {
    func testAppHooksInstallsPollResultsHooks() {
        PollResultsHooks.install(.placeholder)
        XCTAssertNil(PollResultsHooks.shared.pollComposer)

        AppHooks.install()
        XCTAssertNotNil(PollResultsHooks.shared.pollComposer)
        XCTAssertNil(PollResultsHooks.shared.agentRewrite)
        XCTAssertNil(PollResultsHooks.shared.agentGlow)
    }
}
