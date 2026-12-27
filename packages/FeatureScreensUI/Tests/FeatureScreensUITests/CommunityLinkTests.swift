import AccountTestSupport
import InputDataUI; import LoomCore; import LoomUI
import LoomTelegramAPI
import Postbox
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class CommunityLinkTests: XCTestCase {
    func testAHiddenCommunityOrChatIsNotLinked() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), context = FeatureTestAccountContext()
        context.offline = try OfflineAccount.open(at: root.path) { _ in }.account
        let community = testChannel(1).id, chat = testChannel(2).id, ids = [community, chat].map { String($0.toInt64()) }
        for hidden in [community, chat] {
            let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [hidden], isPrivate: false) { $0 != hidden })))
            let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
            let replied = expectation(description: "answered")
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.linkCommunity, [.string(ids[0]), .string(ids[1]), true])), LoomCall(token: .init { if case let .failure(error) = $0 { XCTAssertEqual(error.value, "hidden"); replied.fulfill() } }) { _, _ in }, backend))
            wait(for: [replied], timeout: 15)
        }
    }
}
