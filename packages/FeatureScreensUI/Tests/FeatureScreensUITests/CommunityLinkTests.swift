import AccountTestSupport
import InputDataUI; import LoomCore; import LoomUI
import LoomTelegramAPI
import Postbox; import SwiftSignalKit; import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class CommunityLinkTests: XCTestCase {
    func testAHiddenCommunityOrChatStaysClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), context = FeatureTestAccountContext()
        context.offline = try OfflineAccount.open(at: root.path) { $0.updatePreferencesEntry(key: PreferencesKeys.communitiesState) { _ in PreferencesEntry(CommunitiesState(communityIds: [testChannel(1).id])) } }.account
        let community = testChannel(1).id, chat = testChannel(2).id, ids = [community, chat].map { String($0.toInt64()) }
        for hidden in [community, chat] {
            let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [hidden], isPrivate: false) { $0 != hidden })))
            let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
            for request in [LoomWriteRequest(.linkCommunity, [.string(ids[0]), .string(ids[1]), true]), LoomWriteRequest(.setCommunityAdmin, [.string(ids[0]), .string(ids[1]), .null])] {
                let replied = expectation(description: "answered")
                XCTAssertTrue(page.write(try XCTUnwrap(request), LoomCall(token: .init { if case let .failure(error) = $0 { XCTAssertEqual(error.value, "hidden"); replied.fulfill() } }) { _, _ in }, backend))
                wait(for: [replied], timeout: 15)
            }
        }
        let closed = LoomTelegramReadVisibility(hiddenPeerIds: [community], isPrivate: false) { $0 != community }
        for read in [LoomReadRequest(.communities, []), LoomReadRequest(.admins, [.string(ids[0]), 50]), LoomReadRequest(.communityRequests, [.string(ids[0])])] {
            for start in [closed, LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }] {
                let visibility = Promise(start), cleared = expectation(description: "cleared"), shown = expectation(description: "shown")
                (cleared.assertForOverFulfill, shown.assertForOverFulfill) = (false, false)
                let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: visibility.get()))
                let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
                var isHidden = !start.isVisible(community)
                let stop = try XCTUnwrap(page.observe(try XCTUnwrap(read), LoomCall(token: .init { _ in }) { _, _ in }, backend) {
                    if $0.value == .null || $0.value == ["ids": [], "details": [:]] { XCTAssertTrue(isHidden); cleared.fulfill(); shown.fulfill() } else { XCTAssertTrue(start.isVisible(community)); shown.fulfill() }
                })
                wait(for: [shown], timeout: 15)
                isHidden = true
                visibility.set(.single(closed))
                wait(for: [cleared], timeout: 15)
                stop()
            }
        }
    }
}
