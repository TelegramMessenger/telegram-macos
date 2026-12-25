import LoomAppKit
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import InputView
@testable import ChatInputText

final class TextInputAttributeIdentityMacTests: XCTestCase {
    private func mentions(in string: String, _ ranges: [NSRange], sharing: Bool = false) -> [NSRange] {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let shared = ChatTextInputTextMentionAttribute(peerId: peer)
        let view = detachedEditor()
        view.textStorage.setAttributedString(NSAttributedString(string: string))
        let storage = view.textStorage
        for range in ranges {
            storage.addAttribute(TextInputAttributes.textMention, value: sharing ? shared : ChatTextInputTextMentionAttribute(peerId: peer), range: range)
        }
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
        var found: [NSRange] = []
        storage.enumerateAttribute(TextInputAttributes.textMention, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { found.append(range) }
        }
        return found
    }

    func testMentioningTheSamePersonTwiceKeepsBothMentions() {
        let both = [NSRange(location: 0, length: 3), NSRange(location: 8, length: 3)]
        XCTAssertEqual(mentions(in: "Bob and Bob", both), both)
    }

    func testAMentionSplitByPunctuationKeepsOnlyItsFirstPart() {
        XCTAssertEqual(mentions(in: "Bob, Ray", [NSRange(location: 0, length: 3), NSRange(location: 5, length: 3)], sharing: true), [NSRange(location: 0, length: 3)])
    }

    func testTouchingMentionsOfOnePersonBecomeOneMention() {
        XCTAssertEqual(mentions(in: "BobRay", [NSRange(location: 0, length: 3), NSRange(location: 3, length: 3)]), [NSRange(location: 0, length: 6)])
    }
}
