import AppKit
import ChatCore
import ChatDrawnRows
import LoomCompiler
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import LoomAppKit; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func factCheck(_ text: String, entities: [MessageTextEntity] = [], revealed: Bool = false) throws -> FactCheckMessageLayout {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        let peer = user(peerId, name: "Channel")
        let attr = FactCheckMessageAttribute(content: .Loaded(text: text, entities: entities, country: "US"), hash: 1)
        let msg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: "Claim", attributes: [attr], peers: SimpleDictionary([peerId: peer]))
        let bubble = theme.chat.bubble(true, true)
        return FactCheckMessageLayout(msg, factCheck: attr, context: context, presentation: WPLayoutPresentation(text: bubble.text, activity: .init(main: .systemBlue), link: bubble.link, selectText: bubble.selectText, ivIcon: try makeChatTestImage(CGSize(width: 4, height: 4)), renderType: .bubble, pattern: nil), chatInteraction: ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history), revealed: revealed)
    }

    func testFactCheckLayoutFoldingRemeasureEntitiesAndRevealActions() throws {
        let short = try factCheck("One\nTwo"); short.measure(for: 300)
        XCTAssertTrue(short.text.lineCount == 2 && short.size == CGSize(width: 300, height: 56))
        let folded = try factCheck("One\nTwo\nThree"); folded.measure(for: 300)
        XCTAssertTrue(folded.text.lineCount == 3 && folded.text.layoutSize.height == 48 && folded.size == CGSize(width: 300, height: 69) && folded.clarification == nil)
        let revealed = try factCheck("One\nTwo\nThree", revealed: true); revealed.measure(for: 300)
        let clar = try XCTUnwrap(revealed.clarification)
        XCTAssertTrue(clar.lineCount > 1 && clar.layoutSize.height == CGFloat(clar.lineCount) * 13 && revealed.size == CGSize(width: 300, height: 80 + clar.layoutSize.height))

        let narrow = try factCheck("One"); narrow.measure(for: 40)
        XCTAssertTrue(narrow.title.layoutSize.height == 16 && narrow.whatThisLayout.layoutSize.height == 13 && narrow.size.width == narrow.title.layoutSize.width + narrow.whatThisLayout.layoutSize.width + 30)

        let remeasure = try factCheck("The claim that the bridge was closed for the whole summer is wrong, it was open on every day except one.")
        remeasure.measure(for: 300)
        let wide = remeasure.text, wideLines = wide.lineCount
        remeasure.text.selectedRange.range = NSRange(location: 4, length: 5)
        remeasure.measure(for: 300); XCTAssertTrue(remeasure.text === wide)
        remeasure.measure(for: 220)
        XCTAssertTrue(remeasure.text.lineCount > wideLines && remeasure.text.layoutSize.width <= 200 && remeasure.text.selectedRange.range == NSRange(location: 4, length: 5))
        let narrowSize = remeasure.size
        remeasure.measure(for: 300); remeasure.measure(for: 220); XCTAssertEqual(remeasure.size, narrowSize)

        let entities = [MessageTextEntity(range: 0 ..< 4, type: .Bold), MessageTextEntity(range: 6 ..< 12, type: .Spoiler), MessageTextEntity(range: 17 ..< 19, type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_011))]
        for (isRev, suffixes) in [(false, ["fct", "fcw", "fcx"]), (true, ["fct", "fcw", "fcx", "fcc"])] {
            let layout = try factCheck("Bold, hidden and \u{1F600}\nsecond line\nthird line", entities: entities, revealed: isRev)
            layout.measure(for: 300)
            var chrome = ChatLoomDrawnRowChrome()
            XCTAssertTrue(ChatLoomDrawnRowChrome.addFactCheck(layout, frame: CGRect(origin: CGPoint(x: 40, y: 60), size: layout.size), into: &chrome))
            XCTAssertEqual(chrome.parts.map(\.suffix), suffixes)
            guard case let .record(bodyPlan) = chrome.factCheck?["tx"], case let .record(arrow) = chrome.factCheck?["ar"] else { return XCTFail() }
            XCTAssertTrue(bodyPlan["m"] == .bool(!isRev) && ChatHistoryStatus.rect(.record(arrow)) == CGRect(x: 40 + layout.size.width - 25, y: 60 + layout.size.height - 14, width: 15, height: 9) && arrow["c"] == ChatLoomDrawnRecord.color(layout.presentation.activity.main) && chrome.pictures.isEmpty && chrome.families.contains(.richText))
            var links: [String: ChatLoomTextBubble.Link] = [:]
            let body = try XCTUnwrap(ChatLoomTextBubble.hostParts(chrome.parts, prefix: "f", palette: 0, families: chrome.families, links: &links)?.first { $0.id == "f.fcx" }?.layout)
            XCTAssertTrue(body.lines.count == 3 && body.origins.map(\.y) == [13, 29, 45] && body.spoilers.count == 1 && body.emojis.count == 1)
        }

        var clicks: [MessageId] = []
        folded.chatInteraction.revealFactCheck = { clicks.append($0) }
        let frame = CGRect(origin: CGPoint(x: 40, y: 60), size: folded.size)
        let root = LoomView(document: try LoomCompiler.compile("ZStack {}"), rendersInitially: false)
        func click(_ layout: FactCheckMessageLayout, _ x: CGFloat, _ y: CGFloat) -> Bool {
            ChatLoomDrawnRowActions.factCheck(layout, frame: frame, local: CGPoint(x: frame.minX + x, y: frame.minY + y), root: root, rootRect: { $0 })
        }
        XCTAssertTrue(click(folded, frame.width - 17, frame.height - 9) && click(folded, 12, 20) && !click(folded, frame.width - 60, 30) && !click(short, 12, 20))
        XCTAssertEqual(clicks, [folded.message.id, folded.message.id])
    }
}
