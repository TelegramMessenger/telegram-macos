import XCTest
import ChatModeTypes
import InputDataUI
import LoomUI
import TelegramCore
import TelegramUtils
@testable import ChatInputPanel
@testable import ChatUI

final class ChatSlowModePendingIdsTests: XCTestCase {
    private let slowChat = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))
    private let otherChat = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))

    private func id(_ peerId: EnginePeer.Id, _ id: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Local, id: id)
    }

    func testUploadsInOtherChatsDoNotLockSlowMode() {
        let unsent: Set<EngineMessage.Id> = [id(otherChat, 1), id(otherChat, 2)]
        XCTAssertEqual(slowModePendingIds(unsent, peerId: slowChat), [])
    }

    func testOnlyThisChatsPendingMessagesAreKept() {
        let unsent: Set<EngineMessage.Id> = [id(otherChat, 1), id(slowChat, 5), id(slowChat, 3)]
        XCTAssertEqual(slowModePendingIds(unsent, peerId: slowChat), [id(slowChat, 3), id(slowChat, 5)])
    }
}

#if DEBUG
extension ChatHistoryMediaModeTests {
    func testAClickDuringSlowModeSaysHowLongToWait() throws {
        try cardContext { _, _, interaction in
            let button = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 40, height: 40)), previous = LoomTooltip.onShow
            var shown: [String] = []
            LoomTooltip.onShow = { region, text, _ in if region.view === button { shown.append(text) } }
            defer { LoomTooltip.onShow = previous }
            ChatInputSendModel.slowModeTap(interaction, anchor: .init(view: button, rect: button.bounds))
            XCTAssertEqual(shown, [])
            interaction.update { $0.updatingHeader { $0.slowMode = SlowMode(validUntil: Int32(Date().timeIntervalSince1970) + 65, timeout: 65) } }
            ChatInputSendModel.slowModeTap(interaction, anchor: .init(view: button, rect: button.bounds))
            XCTAssertEqual(shown, [slowModeTooltipText(65)])
        }
    }
}
#endif
