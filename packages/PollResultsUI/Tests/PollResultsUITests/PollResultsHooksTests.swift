import Postbox
import SwiftSignalKit
import XCTest
@testable import PollResultsUI

final class PollResultsHooksTests: XCTestCase {
    func testSharedHooksDefaultWithoutInstallationAndCanBeReplaced() {
        XCTAssertNil(PollResultsHooks.shared.agentRewrite)
        XCTAssertNil(PollResultsHooks.shared.agentGlow)
        defer { PollResultsHooks.install(PollResultsHooks()) }

        var hooks = PollResultsHooks()
        hooks.agentRewrite = { _, _, text in .single(text) }
        PollResultsHooks.install(hooks)
        XCTAssertNotNil(PollResultsHooks.shared.agentRewrite)
        XCTAssertNil(PollResultsHooks.shared.agentGlow)
    }
}
