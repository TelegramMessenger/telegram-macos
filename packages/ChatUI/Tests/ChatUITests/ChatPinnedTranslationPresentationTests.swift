import XCTest
import TelegramCore
import ChatHistoryModel
@testable import ChatHeaderPanels
@testable import ChatUI

final class ChatPinnedTranslationPresentationTests: XCTestCase {
    private let accountId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let chatId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))

    private func message(_ text: String = "Pinned text", incoming: Bool = false, version: UInt32 = 0, attributes: [EngineMessage.Attribute] = []) -> EngineRawMessage {
        makeChatTestMessage(stableId: 1, stableVersion: version, id: EngineMessage.Id(peerId: chatId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0, flags: incoming ? [.Incoming] : [], text: text, attributes: attributes)
    }

    private func state(for message: EngineRawMessage) -> ChatLiveTranslateContext.State {
        var s = ChatLiveTranslateContext.State.default
        s.canTranslate = true; s.translate = true; s.to = "en"
        s.result[.init(id: message.id, toLang: "en")] = .loading(toLang: "en")
        return s
    }

    func testPinnedTranslationEligibilityVersioningContentEditsAndIncomingPins() {
        let pinned = message()
        var source = state(for: pinned)
        let before = ChatPresentationInterfaceState.TranslateState(source)
        XCTAssertNil(before.pinnedTranslationResult(for: pinned, accountPeerId: accountId))
        source.translationEligibility[.init(id: pinned.id, toLang: "en")] = ChatTranslationSource(pinned)
        let after = ChatPresentationInterfaceState.TranslateState(source)
        XCTAssertTrue(before != after && after.translationEligibility == source.translationEligibility && after.pinnedTranslationResult(for: pinned, accountPeerId: accountId) == .loading(toLang: "en"))

        for res: ChatLiveTranslateContext.State.Result in [.loading(toLang: "en"), .complete(toLang: "en")] {
            source.result[.init(id: pinned.id, toLang: "en")] = res
            let proj = ChatPresentationInterfaceState.TranslateState(source)
            XCTAssertTrue(proj.pinnedTranslationResult(for: message(version: 1), accountPeerId: accountId) == res && proj.pinnedTranslationResult(for: message(version: 9), accountPeerId: accountId) == res)
        }

        source.result[.init(id: pinned.id, toLang: "en")] = .loading(toLang: "en")
        var proj = ChatPresentationInterfaceState.TranslateState(source)
        XCTAssertNil(proj.pinnedTranslationResult(for: message("Edited text", version: 1), accountPeerId: accountId))
        proj.to = "ru"; proj.result[.init(id: pinned.id, toLang: "ru")] = .complete(toLang: "ru")
        XCTAssertNil(proj.pinnedTranslationResult(for: pinned, accountPeerId: accountId))
        proj.to = "en"; proj.translate = false
        XCTAssertNil(proj.pinnedTranslationResult(for: pinned, accountPeerId: accountId))
        proj.translate = true; proj.canTranslate = false
        XCTAssertNil(proj.pinnedTranslationResult(for: pinned, accountPeerId: accountId))

        let entityEdited = message(version: 1, attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0..<6, type: .Bold)])])
        XCTAssertNil(ChatPresentationInterfaceState.TranslateState(source).pinnedTranslationResult(for: entityEdited, accountPeerId: accountId))
        source.translationEligibility[.init(id: entityEdited.id, toLang: "en")] = ChatTranslationSource(entityEdited)
        XCTAssertEqual(ChatPresentationInterfaceState.TranslateState(source).pinnedTranslationResult(for: entityEdited, accountPeerId: accountId), .loading(toLang: "en"))

        func rich(_ text: String, views: Int32) -> EngineRawMessage {
            message("", version: UInt32(views), attributes: [RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: views), fullInstantPage: nil)])
        }
        let richPin = rich("Original rich text", views: 1)
        var richSrc = state(for: richPin)
        richSrc.translationEligibility[.init(id: richPin.id, toLang: "en")] = ChatTranslationSource(richPin)
        let richProj = ChatPresentationInterfaceState.TranslateState(richSrc)
        XCTAssertEqual(richProj.pinnedTranslationResult(for: rich("Original rich text", views: 2), accountPeerId: accountId), .loading(toLang: "en"))
        XCTAssertNil(richProj.pinnedTranslationResult(for: rich("Edited rich text", views: 2), accountPeerId: accountId))

        let inc = message(incoming: true), incProj = ChatPresentationInterfaceState.TranslateState(state(for: inc))
        XCTAssertTrue(incProj.translationEligibility.isEmpty && incProj.pinnedTranslationResult(for: inc, accountPeerId: accountId) == .loading(toLang: "en") && incProj.pinnedTranslationResult(for: message(incoming: true, version: 1), accountPeerId: accountId) == .loading(toLang: "en"))
    }
}
