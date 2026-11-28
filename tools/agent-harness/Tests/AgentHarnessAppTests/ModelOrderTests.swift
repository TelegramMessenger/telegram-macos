import HarnessCore
import XCTest
@testable import AgentHarnessApp

final class ModelOrderTests: XCTestCase {
    private func account(_ provider: LLMProvider, connected: Bool = false, active: Bool = false) -> Harness.ModelAccount {
        Harness.ModelAccount(provider: provider, connected: connected, active: active, model: nil, detail: nil)
    }

    func testANewUserSeesTheSignInFirstThenKeysThenLocalModels() {
        let ordered = ModelSettingsPage.ordered(LLMProviders.all.map { account($0) }).map(\.provider)
        XCTAssertTrue(ordered.first?.signIn == true, "\(ordered.map(\.id))")
        let firstLocal = ordered.firstIndex { $0.isLocal } ?? ordered.count
        XCTAssertTrue(ordered[..<firstLocal].dropFirst().allSatisfy { !$0.signIn && !$0.isLocal })
        XCTAssertTrue(ordered[firstLocal...].allSatisfy { $0.isLocal || $0.isCustom })
    }

    func testTheAccountInUseAndConnectedOnesStayOnTop() {
        let providers = LLMProviders.all
        let local = providers.first { $0.isLocal }!
        let key = providers.first { !$0.signIn && !$0.isLocal && !$0.isCustom }!
        let ordered = ModelSettingsPage.ordered(providers.map { account($0, connected: $0.id == key.id, active: $0.id == local.id) }).map(\.provider.id)
        XCTAssertEqual(Array(ordered.prefix(2)), [local.id, key.id])
    }
}
