import InputDataUI
import XCTest
import Foundation
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
@testable import ChatUI
@testable import PeerModerationUI

final class ChannelParticipantAvatarMenuTests: ParticipantModerationTestCase {
    private final class Token {}

    func testLateAuthorizationPreservesAvatarSemanticBindingGuards() throws {
        for sameContext in [true, false] {
            let binding = ChatAvatarMenuBinding()
            let account = Token()
            let interaction = Token()
            func context(_ row: Int) -> ChatAvatarContextMenu.MenuContext {
                return .init(account: ObjectIdentifier(account), interaction: ObjectIdentifier(interaction), chatPeerId: channel().id, threadId: nil, mode: .history, rowId: AnyHashable(row), messageId: nil, peer: peer(), chatPeer: .init(channel()), hasStories: false)
            }
            let pipe = ValuePipe<(TelegramChannel?, ChannelParticipant?)>()
            let authorization = ChannelParticipantModerationMenu(accountPeerId: accountPeerId, member: peer(), participant: pipe.signal())
            var calls = 0
            let actions = authorization.items(channel: channel(), participant: nil, restrict: { calls += 1 }, ban: { calls += 1 })
            let menu = LoomMenuHost.menu(actions)
            let factory = try XCTUnwrap(binding.update({ menu }, context: context(1)))
            let open = try XCTUnwrap(factory())
            _ = binding.update({ LoomMenuHost() }, context: context(sameContext ? 1 : 2))
            pipe.putNext((channel(), participant()))
            for item in open.items {
                item.handler?()
            }
            XCTAssertEqual(calls, sameContext ? 2 : 0)
            _ = binding.update(nil)
            actions.forEach { $0.handler?() }
            XCTAssertEqual(calls, sameContext ? 2 : 0)
        }
    }

    func testPromoteIsOfferedOnlyForARoleTheAccountMayEdit() {
        let admins = channel(rights: [.canAddAdmins])
        let cases: [(ChannelParticipant, Bool)] = [
            (participant(), true),
            (participant(admin: true, promotedByAccount: true), true),
            (participant(admin: true), false),
            (.creator(id: peer().id, adminInfo: nil, rank: nil), false)
        ]
        for (target, offered) in cases {
            let pipe = ValuePipe<(TelegramChannel?, ChannelParticipant?)>()
            let menu = ChannelParticipantModerationMenu(accountPeerId: accountPeerId, member: peer(), participant: pipe.signal(), promoting: true)
            var calls = 0
            let items = menu.promoteItems(channel: admins, promote: { calls += 1 })
            XCTAssertEqual(items.map(\.isEnabled), [false])
            pipe.putNext((admins, target))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            items.forEach { $0.handler?() }
            XCTAssertEqual(items.map(\.isEnabled), [offered])
            XCTAssertEqual(calls, offered ? 1 : 0)
        }
    }
}
