import InlineStickerLayer; import AppKit
import ChatCompactRows; import ChatCore; import ChatHistoryModel; import ChatModeTypes
import LoomUI
import Postbox; import TelegramCore; import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import InputView
import XCTest
@testable import ChatUI

private final class PremiumTranscriptContext: MediaModeTestContext { override var isPremium: Bool { true } }

private func transcriptLabel(_ transcript: ChatMediaVoiceLayoutParameters.Transcript, width: CGFloat) throws -> TelegramTextLayout {
    let data = ChatMediaVoiceLayoutParameters.TranscribeData(state: .state(.revealed(true)), transcript: transcript, isPending: false, fontColor: .black, backgroundColor: .clear)
    _ = data.makeSize(width)
    return try XCTUnwrap(data.text)
}

final class ChatVoiceTranscriptTextTests: XCTestCase {
    private let url = "https://telegram.org"

    private func center(of word: String, in label: TelegramTextLayout) throws -> NSPoint {
        let rect = try XCTUnwrap(label.rects(of: (label.value.string as NSString).range(of: word)).first)
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    func testServerTranscriptDividesPhrasesAndSkipsPauses() {
        let times: [AudioTranscriptionMessageAttribute.Timestamp] = [(0, 0), (7, 1000), (7, 1600), (11, 2000)].map { .init(offset: $0.0, milliseconds: $0.1) }
        let attribute = AudioTranscriptionMessageAttribute(id: 1, text: "one two six", isPending: false, didRate: false, error: nil, timestamps: times)
        let words = LocalVoiceTranscript.cloudWords(attribute)
        XCTAssertEqual(words.map(\.start), [0, 0.5, 1.6])
        XCTAssertEqual(words.last?.range, NSRange(location: 8, length: 3))
    }

    func testLinksSelectionAcrossWidthsAndDrag() throws {
        let text = ChatTextSpans(segments: [.init("Please open "), .init("telegram", link: url), .init(" and read the latest news there")], color: .black, font: .systemFont(ofSize: 13))
        let data = ChatMediaVoiceLayoutParameters.TranscribeData(state: .state(.revealed(true)), transcript: .init(text, interactions: TextViewInteractions(), mayItems: true, selectText: PlatformColor(0x0000ff), strokeLinks: false), isPending: false, fontColor: .black, backgroundColor: .clear)
        for width: CGFloat in [400, 110] {
            _ = data.makeSize(width)
            let label = try XCTUnwrap(data.text)
            XCTAssertEqual(label.lineCount > 1, width == 110)
            let link = try XCTUnwrap(label.link(at: try center(of: "telegram", in: label)))
            XCTAssertTrue((link.0 as? String) == url && link.2 == NSRange(location: 12, length: 8))
            XCTAssertNil(label.link(at: try center(of: "Please", in: label)))
            XCTAssertNil(label.link(at: try center(of: "news", in: label)))
        }

        _ = data.makeSize(400)
        let wide = try XCTUnwrap(data.text), manager = SelectManager()
        wide.selectWord(at: try center(of: "latest", in: wide))
        let word = (wide.attributedString.string as NSString).range(of: "latest")
        XCTAssertEqual(wide.selectedRange.range, word)
        manager.add(range: word, layout: wide, header: nil, stableId: 1, index: 0)

        _ = data.makeSize(110)
        let narrow = try XCTUnwrap(data.text)
        XCTAssertTrue(narrow !== wide && narrow.selectedRange.range == word)
        let sel = try XCTUnwrap(narrow.drawnSelectionRects(size: narrow.layoutSize).first)
        XCTAssertTrue(sel.contains(try center(of: "latest", in: narrow)) && sel.minY > 16 && manager.selectedText == "latest")
        manager.removeAll()
        XCTAssertTrue(!narrow.hasSelectText && narrow.drawnSelectionRects(size: narrow.layoutSize).isEmpty && manager.isEmpty)

        let end = try center(of: "latest", in: narrow)
        let range = narrow.drawnSelectedRange(startPoint: NSPoint(x: 1, y: 8), currentPoint: end)
        XCTAssertTrue(range.location == 0 && NSLocationInRange(NSMaxRange(range), (narrow.value.string as NSString).range(of: "latest")) && narrow.drawnSelectedRange(startPoint: end, currentPoint: NSPoint(x: 1, y: 8)) == range)
    }
}

extension ChatHistoryMediaModeTests {
    func testTranscriptCopyProtectionColorsAndFailedErrorStyling() throws {
        applyMacEnglishStrings()
        installChatCompactRowsHooksIfNeeded()
        let restrict = ChatCompactRowsHooks.shared.restrictCopyingWhen
        try cardContext { _, peer, interaction in
            do {
                defer { ChatCompactRowsHooks.shared.restrictCopyingWhen = restrict }
                for protected in [false, true] {
                    let message = bubbleMessage(flags: protected ? [.Incoming, .CopyProtected] : [.Incoming], peer: peer, author: peer, media: [])
                    var isBlocked: (() -> Bool)?, restricted: TextViewInteractions?
                    ChatCompactRowsHooks.shared.restrictCopyingWhen = { interactions, limited, chat, blocked in
                        XCTAssertTrue(limited.id == message.id && chat === interaction)
                        restricted = interactions; isBlocked = blocked
                    }
                    let label = try transcriptLabel(ChatCompactAttachmentItem.transcript("Some words", color: .black, message: message, interaction: interaction, presentation: theme, incoming: true, bubbled: true), width: 300)
                    XCTAssertTrue(isBlocked?() == protected && restricted === label.interactions && label.mayItems == !protected && label.alwaysStaticItems)
                }
            }

            let plainMsg = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [])
            let text = "See https://telegram.org and @durov"
            for (incoming, bubbled) in [(true, true), (false, true), (true, false)] {
                let bubble = theme.chat.bubble(incoming, bubbled)
                let label = try transcriptLabel(ChatCompactAttachmentItem.transcript(text, color: bubble.text, message: plainMsg, interaction: interaction, presentation: theme, incoming: incoming, bubbled: bubbled), width: 400)
                var range = NSRange()
                let attrs = label.attributedString.attributes(at: 0, longestEffectiveRange: &range, in: NSRange(location: 0, length: label.attributedString.length))
                XCTAssertTrue(label.attributedString.string == text && range == NSRange(location: 0, length: label.attributedString.length) && (attrs[.foregroundColor] as? NSColor)?.cgColor == bubble.text.cgColor && (attrs[.font] as? NSFont) == LoomFont.normal(theme.fontSize) as NSFont && attrs[.link] == nil && label.selectText == bubble.selectText && label.strokeLinks == bubble.strokeLinks)
            }
        }

        let error = try XCTUnwrap(macEnglishStrings()["Chat.Voice.Transribe.Error"])
        let account = try sharedCardAccount()
        let context = PremiumTranscriptContext(account: account.account, accountManager: account.accountManager)
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Friend")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 8), resource: LocalFileMediaResource(fileId: 8), mimeType: "audio/ogg", size: 4096, attributes: [.Audio(isVoice: true, duration: 6, title: nil, performer: nil, waveform: nil)])
        let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [file])
        for state in [MessageEntryAdditionalData(transribeState: .revealed(false)), MessageEntryAdditionalData(usesLocalVoiceTranscription: true, localVoiceTranscription: .failed("voice"))] {
            let item = try XCTUnwrap(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, state)), interaction: interaction, presentation: theme))
            let data = try XCTUnwrap(item.parameters.voice?.transcription), label = try XCTUnwrap(data.text), gray = item.parameters.presentation.grayText
            XCTAssertTrue(label.value.string == error && (label.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == gray.nsColor && data.fontColor == gray && !data.isPending)
        }
    }
}
