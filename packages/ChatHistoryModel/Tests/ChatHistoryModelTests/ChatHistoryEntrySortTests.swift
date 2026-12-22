import AppKit; import Colors; import LoomCore; import LoomUI
import XCTest
import Postbox
import TelegramCore
import ColorPalette
import ThemeSettings
import TelegramTheme
@testable import ChatHistoryModel

private let installTestThemeOnce: Void = {
    _ = NSApplication.shared
    let image = NSImage(size: NSSize(width: 24, height: 24))
    image.lockFocus()
    PlatformColor.black.nsColor.setFill()
    NSRect(x: 2, y: 2, width: 20, height: 20).fill()
    image.unlockFocus()
    TelegramThemeHooks.install(TelegramThemeHooks(
        image: { _ in LoomImage(image) },
        icons: { generateIcons(from: $0, bubbled: $1) },
        setDefaultTheme: { _ in },
        liteMode: { .standart },
        darkAppearance: { theme }
    ))
    telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
}()

final class ChatHistoryEntrySortTests: XCTestCase {
    override class func setUp() { ChatHistoryModelHooks.install(.placeholder) }
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(41))
    private func entry(_ value: Int32, timestamp: Int32, kind: Int) -> ChatHistoryEntry {
        let index = MessageIndex(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: value), timestamp: timestamp)
        switch kind {
        case 0: return .topThreadInset(CGFloat(value), index, .list)
        case 1: return .commentsHeader(true, index, .list)
        default: return .repliesHeader(false, index, .bubble)
        }
    }

    private func signature(_ entries: [ChatHistoryEntry]) -> [String] {
        entries.map { "\($0.index)|\($0.stableId)" }
    }

    func testSyntaxKeyIncludesContentAndEveryThemeField() {
        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2)
        let font = LoomFont.systemFont(ofSize: 13)
        let differentFont = LoomFont.systemFont(ofSize: 14)
        func key(code: String = "x", dark: Bool = false, color: PlatformColor = .black, text: LoomFont? = nil, italic: LoomFont? = nil, medium: LoomFont? = nil) -> CodeSyntaxKey {
            let theme = CodeSyntaxThemeKey(dark: dark, textColor: color, textFont: text ?? font, italicFont: italic ?? font, mediumFont: medium ?? font)
            return CodeSyntaxKey(messageId: id, range: NSRange(location: 0, length: 1), language: "swift", code: code, theme: theme)
        }
        let original = key()
        XCTAssertEqual(original, key())
        for other in [key(code: "y"), key(dark: true), key(color: .white), key(text: differentFont), key(italic: differentFont), key(medium: differentFont)] {
            XCTAssertNotEqual(original, other)
        }
    }

    func testHistoryDaysMatchCalendarWhenCrossingMidnightInEitherDirection() throws {
        let calendar = Calendar.current
        var lookup = ChatHistoryDayLookup()
        for day in 0 ..< 370 {
            let date = Date(timeIntervalSince1970: 1_704_067_200 + Double(day) * 86_400)
            let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: date))
            let start = Int32(interval.start.timeIntervalSince1970)
            let end = Int32(interval.end.timeIntervalSince1970)
            for timestamp in [start, end - 1, end, end - 1, start - 1, start] {
                let sample = Date(timeIntervalSince1970: TimeInterval(timestamp))
                XCTAssertEqual(lookup.id(for: timestamp), Int64(calendar.startOfDay(for: sample).timeIntervalSince1970))
            }
        }
    }

    func testStableOrderAtProjectionWindowBoundaries() {
        for count in [2_047, 2_048, 2_049, 4_096] {
            let entries = (0 ..< count).map { position in
                let value = Int32((position * 7) % 19)
                return self.entry(value, timestamp: 1_000 + value % 3, kind: position % 3)
            }
            XCTAssertEqual(self.signature(sortedHistoryEntries(entries)), self.signature(entries.sorted()))
        }
    }

    func testSortedHistoryEntriesMatchesTheStandardSortIncludingTies() {
        var generator = SystemRandomNumberGenerator()
        for round in 0 ..< 200 {
            let count = round % 40
            var entries: [ChatHistoryEntry] = []
            for _ in 0 ..< count {
                let value = Int32.random(in: 1 ... 12, using: &generator)
                entries.append(self.entry(value, timestamp: 1000 + value % 4, kind: Int.random(in: 0 ... 2, using: &generator)))
            }
            XCTAssertEqual(self.signature(sortedHistoryEntries(entries)), self.signature(entries.sorted()))
            let ordered = entries.sorted()
            XCTAssertEqual(self.signature(sortedHistoryEntries(ordered)), self.signature(ordered))
        }
    }

    func testAnimatedEmojiCandidateKeySkipsAsciiAndMatchesEmoji() {
        func makeMsg(_ id: Int32, _ text: String) -> Message {
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: text, attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(1, "")))
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(2, "ok")))
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(3, "1234567")))
        XCTAssertEqual(animatedEmojiStickerCandidateKey(makeMsg(4, "😀")), "😀")
        XCTAssertEqual(animatedEmojiStickerCandidateKey(makeMsg(5, "👍🏻")), "👍")
        XCTAssertNil(animatedEmojiStickerCandidateKey(makeMsg(6, "😀😀😀😀")))
    }

    func testMessageEntriesPreservesUnreadOrderAndPerMessageAdditionalData() {
        _ = installTestThemeOnce
        var history: [MessageHistoryEntry] = []
        for i in 1 ... 30 {
            let id = MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: Int32(i))
            let ts: Int32 = 1_704_067_200 + Int32(i) * 60
            let msg = Message(stableId: UInt32(i), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: ts, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: i % 2 == 0 ? "ok" : "message \(i)", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            history.append(MessageHistoryEntry(message: msg, isRead: i <= 15, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        let m1 = history[0].message.id
        let m2 = history[1].message.id
        let m3 = history[2].message.id
        let m4 = history[3].message.id
        let unreadIndex = MessageIndex(history[14].message)
        let entries = messageEntries(
            history,
            maxReadIndex: unreadIndex,
            dayGrouping: true,
            renderType: .bubble,
            includeBottom: true,
            pollAnswersLoading: [m4: ChatPollStateData(identifiers: [Data([1])], isLoading: true)],
            quoteRevealed: [QuoteMessageIndex(messageId: m2, index: 0)],
            detailsExpanded: [DetailsMessageIndex(messageId: m3, index: 1)]
        )
        XCTAssertEqual(self.signature(entries), self.signature(entries.sorted()))
        if case .bottom = entries.last {
        } else {
            XCTFail("Expected .bottom last")
        }
        let unreadPos = entries.firstIndex {
            if case .UnreadEntry = $0 { return true }
            return false
        }
        XCTAssertNotNil(unreadPos)
        let byId = Dictionary(uniqueKeysWithValues: entries.compactMap { entry -> (MessageId, MessageEntryAdditionalData)? in
            guard let msg = entry.message else { return nil }
            return (msg.id, entry.additionalData)
        })
        XCTAssertTrue(byId[m4]?.pollStateData.isLoading == true)
        XCTAssertEqual(byId[m2]?.quoteRevealed, [0])
        XCTAssertEqual(byId[m3]?.detailsExpanded, [1])
        XCTAssertTrue(byId[m1]?.pollStateData.isLoading == false)
        XCTAssertTrue(byId[m1]?.quoteRevealed.isEmpty == true)
        XCTAssertTrue(byId[m1]?.detailsExpanded.isEmpty == true)
    }
}
