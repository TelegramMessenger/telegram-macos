import AppKit
import CoreText
import InlineStickerLayer
import LocalAnimations
import Postbox
import TelegramCore
import TelegramMedia
import XCTest
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import InputView
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomDrawnStickerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, size: CGFloat = 13, bigEmoji: Bool = false, extra: [NSAttributedString.Key: Any] = [:]) -> TelegramTextLayout {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white]
        attributes.merge(extra) { _, added in added }
        return TelegramTextLayout(NSAttributedString(string: string, attributes: attributes), width: 200, isBigEmoji: bigEmoji)
    }

    private func part(_ suffix: String, _ layout: TelegramTextLayout, at origin: CGPoint, slot: ChatLoomDrawnSticker.Slot) -> ChatLoomDrawnSticker.Part {
        .init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: origin), slot: slot)
    }

    private func sticker(families: ChatLoomBubbleFamilies = .stickers, reactions: CGRect? = nil) throws -> ChatLoomDrawnSticker {
        let content = CGRect(x: 300, y: 4, width: 180, height: 180)
        let stamp = CGRect(x: 406, y: 162, width: 52, height: 18)
        var candidate = ChatLoomDrawnSticker(kind: .sticker, content: content)
        candidate.pill = .init(frame: stamp.offsetBy(dx: -content.minX, dy: -content.minY), blur: true)
        candidate.parts = [part("d", text("14:30"), at: CGPoint(x: 412, y: 164), slot: .pill), part("f", text("Forward"), at: CGPoint(x: 10, y: 6), slot: .box(0))]
        candidate.marks = [.init(image: try makeChatTestImage(CGSize(width: 16, height: 16), gray: 0.4), frame: CGRect(x: 448, y: 167, width: 9, height: 7))]
        let box = ChatLoomTextBubble.Box(frame: CGRect(x: 174, y: 10, width: 120, height: 40), color: .white, radius: .cornerRadius)
        candidate.boxes = [box]
        candidate.regions = [(.media, content), (.status, stamp), (.forwardName, box.frame)]
        if let reactions { candidate.regions.append((.reactions, reactions)) }
        candidate.families = families
        return candidate
    }

    private func sources(_ value: Value?) -> [String] {
        (value?.asList ?? []).compactMap { if case let .record(record) = $0 { return record["s"]?.asString }; return nil }
    }

    func testStickerRecordListModeFamilyGatingAndReactionRejection() throws {
        XCTAssertEqual(ChatLoomDrawnSticker.family(.sticker), .stickers)
        XCTAssertEqual(ChatLoomDrawnSticker.family(.dice), .dice)
        XCTAssertEqual(ChatLoomDrawnSticker.family(.bigEmoji), .bigEmoji)

        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let token = NSObject()
        let firstSticker = try sticker()
        scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .sticker(firstSticker))
        let row = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["d", "f"])
        XCTAssertEqual(row.regions.map(\.region), [.media, .status, .forwardName])
        guard case let .record(record) = row.value, case let .record(pill) = record["pill"],
              case let .record(check)? = pill["marks"]?.asList?.first, let checkName = check["n"]?.asString,
              case let .record(box)? = record["boxes"]?.asList?.first, case let .record(header)? = box["parts"]?.asList?.first else {
            return XCTFail("Missing sticker record fields")
        }
        XCTAssertEqual(record["bg"], .null)
        XCTAssertEqual(sources(record["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)7"])
        XCTAssertEqual(pill["id"], .string("\(ChatLoomDrawnSticker.pillPrefix)7"))
        XCTAssertEqual(pill["x"], .double(106))
        XCTAssertNotNil(scope.images.image(checkName))
        XCTAssertEqual(header["x"], .double(10))
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)

        var listDice = ChatLoomDrawnSticker(kind: .dice, content: CGRect(x: 60, y: 8, width: 120, height: 120))
        listDice.families = .dice
        listDice.background = "#123456"
        scope.begin(token, key: 2, revision: 1, palette: palette, candidate: .sticker(listDice))
        guard case let .record(diceRec) = scope.registration(for: 2)?.value else { return XCTFail("Missing dice record") }
        XCTAssertEqual(diceRec["bg"], .string("#123456"))
        XCTAssertEqual(diceRec["pill"], .null)
        XCTAssertEqual(sources(diceRec["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)2"])
        scope.end(token)

        let off = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: ChatLoomBubbleFamilies.all.subtracting(.stickers)))
        let first = NSObject(), second = NSObject(), third = NSObject()
        let offSticker = try sticker()
        off.begin(first, key: 1, revision: 1, palette: palette, candidate: .sticker(offSticker))
        XCTAssertNil(off.registration(for: 1))
        XCTAssertEqual(off.familyRejects, 1)

        let reactions = try sticker(families: [.stickers, .reactions], reactions: CGRect(x: 300, y: 188, width: 90, height: 28))
        scope.begin(second, key: 2, revision: 1, palette: palette, candidate: .sticker(reactions))
        XCTAssertNil(scope.registration(for: 2))
        scope.rowItem = { _ in nil }
        scope.begin(third, key: 3, revision: 1, palette: palette, candidate: .sticker(reactions))
        guard case let .record(rRec) = scope.registration(for: 3)?.value else { return XCTFail("Missing media") }
        XCTAssertEqual(sources(rRec["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)3"])
        XCTAssertNil(rRec["reactions"]?.asList)
        XCTAssertNil(scope.mediaControl(source: "\(ChatLoomDrawnSticker.mediaSourcePrefix)3", size: NSSize(width: 20, height: 20)))
        withExtendedLifetime((first, second, third)) {}
    }

    func testBigEmojiSelectionSuppressionLiftOrderAndCutoutStory() throws {
        let big = text("😀😎🎉", size: 40, bigEmoji: true).selectable(alwaysStaticItems: true)
        let host = try XCTUnwrap(ChatLoomDrawnSticker.embeddedLayout(big, drawingSize: big.layoutSize, paletteIdentity: 3))
        XCTAssertEqual(host.origins.map(\.y), big.lines.map { $0.frame.minY - 4 })
        XCTAssertEqual(big.drawnOrigins.map(\.y), big.lines.map(\.frame.minY))
        XCTAssertNotNil(ChatLoomDrawnSticker.embeddedLayout(text("😀", size: 40, bigEmoji: true, extra: [TextInputAttributes.customEmoji: NSObject()]).selectable(alwaysStaticItems: true), drawingSize: big.layoutSize, paletteIdentity: 3))

        let story = TelegramTextLayout(NSAttributedString(string: "Story", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray]), width: 200, lineLimit: 1, cutouts: .init(topLeading: CGSize(width: 36, height: 18)))
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(story), [.richText])
        XCTAssertEqual(try XCTUnwrap(ChatLoomDrawnSticker.embeddedLayout(story, drawingSize: story.layoutSize, paletteIdentity: 1)).origins.map(\.y), story.lines.map(\.frame.minY))

        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        scope.rowItem = { _ in nil }
        let content = CGRect(x: 320, y: 6, width: 120, height: 60)
        let body = text("😀😎", size: 40, bigEmoji: true).selectable(alwaysStaticItems: true)
        let date = text("14:30")
        var candidate = ChatLoomDrawnSticker(kind: .bigEmoji, content: content)
        candidate.pill = .init(frame: CGRect(x: 60, y: 46, width: 52, height: 18), blur: false)
        candidate.parts = [part("d", date, at: CGPoint(x: 386, y: 54), slot: .pill), .init(suffix: "t", text: .init(body, drawingSize: body.layoutSize, origin: content.origin), slot: .body)]
        candidate.texts = [ChatLoomDrawnText(frame: CGRect(origin: content.origin, size: body.layoutSize), layout: body, role: .body), ChatLoomDrawnText(frame: CGRect(x: 386, y: 54, width: 30, height: 14), layout: date, role: .time, selectable: false)]
        candidate.regions = [(.reactions, CGRect(x: 320, y: 70, width: 60, height: 28))]
        candidate.insertAnchor = 0.25
        candidate.animatesInsert = true
        candidate.families = [.bigEmoji, .reactions]
        XCTAssertFalse(candidate.hostsMedia)

        func admit(_ revision: Int) -> ChatLoomTextBubble.Registered? {
            let token = NSObject()
            scope.begin(token, key: 4, revision: revision, palette: LoomTheme.light.identity, candidate: .sticker(candidate))
            defer { scope.end(token) }
            return scope.registration(for: 4)
        }
        let initial = try XCTUnwrap(admit(1))
        XCTAssertEqual(initial.texts.map(\.role), [.body, .time])
        guard case let .record(rec) = initial.value else { return XCTFail("Missing record") }
        XCTAssertEqual(rec["ax"], .double(0.25))
        XCTAssertEqual(rec["ia"], .bool(true))
        XCTAssertTrue((rec["media"]?.asList ?? []).isEmpty)

        body.selectedRange.range = NSRange(location: 0, length: 2)
        XCTAssertNil(admit(2))
        XCTAssertEqual(body.drawnSelectionRects(size: body.layoutSize).count, 1)
        body.selectedRange.range = NSRange(location: NSNotFound, length: 0)
        XCTAssertNotNil(admit(3))
    }

    func testCardAndGiveawayStickerLayersFollowLoomPlayback() throws {
        installChatDrawnRowsHooksIfNeeded()
        XCTAssertTrue(ChatLoomDrawnCard.hostsLayer("chatcard:12:gift.sticker.3") && ChatLoomDrawnCard.hostsLayer("chatcard:12:action.video.5"))
        XCTAssertFalse(ChatLoomDrawnCard.hostsLayer("chatcard:x:gift.sticker") || ChatLoomDrawnCard.hostsLayer("chatrich:12:gw:gift"))
        XCTAssertTrue(ChatLoomDrawnRich.hostsLayer("chatrich:4:gw:\(LocalAnimatedSticker.premium_gift_3.rawValue)"))
        XCTAssertNil(ChatLoomDrawnGiveaway.hostedLayer(argument: "not-a-sticker"))
        let hosted = try XCTUnwrap(ChatLoomDrawnGiveaway.hostedLayer(argument: LocalAnimatedSticker.premium_gift_3.rawValue) as? ChatLoomDrawnLocalStickerLayer)
        XCTAssertTrue(hosted.playsMedia && hosted.layer === hosted.player.layer)
        XCTAssertEqual(ChatDrawnRowsHooks.shared.localStickerPolicy(.premium_gift_3), .onceEnd)
        XCTAssertEqual(ChatDrawnRowsHooks.shared.localStickerPolicy(.gift), .once)

        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_lottie.tgs")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: sample.path), "the telegram-ios sample stickers are not checked out")
        let data = try Data(contentsOf: sample)
        let layer = ChatLoomDrawnLocalStickerLayer(sticker: .premium_gift_3, policy: .loop, data: { data })
        layer.resize(CGSize(width: 80, height: 80))
        XCTAssertEqual(layer.player.animation?.playPolicy, .framesCount(1))
        layer.setPlayable(true)
        XCTAssertEqual(layer.player.animation?.playPolicy, .loop)
        let loaded = layer.player.animation
        layer.setPlayable(true)
        XCTAssertTrue(layer.player.animation === loaded)
        layer.setPlayable(false)
        guard case let .loopAt(_, range)? = layer.player.animation?.playPolicy else { return XCTFail("Expected a paused frame") }
        XCTAssertEqual(range.lowerBound, range.upperBound)
    }
}

extension ChatHistoryMediaModeTests {
    func testStickerWithKnownMissingDataShowsItsPlaceholderInTheSameCommitAsTheLayer() throws {
        func sticker(_ id: Int64) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
                              resource: CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 1, size: 4096, fileReference: nil, fileName: "sticker.tgs"),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 4096,
                              attributes: [.Sticker(displayText: "\u{1F600}", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .FileName(fileName: "sticker.tgs")],
                              alternativeRepresentations: [])
        }
        try cardContext { context, _, _ in
            let missing = sticker(9_100_001)
            let prepared = expectation(description: "prepared off main")
            DispatchQueue.global().async {
                InlineStickerResourceState.prepare(missing.resource, mediaBox: context.account.postbox.mediaBox)
                prepared.fulfill()
            }
            wait(for: [prepared], timeout: 5)
            XCTAssertEqual(InlineStickerResourceState.isComplete(missing.resource.id), false)
            XCTAssertTrue(InlineStickerItemLayer(account: context.account, file: missing, size: NSMakeSize(120, 120)).showsPlaceholder)

            let unknown = sticker(9_100_002)
            XCTAssertNil(InlineStickerResourceState.isComplete(unknown.resource.id))
            let later = InlineStickerItemLayer(account: context.account, file: unknown, size: NSMakeSize(120, 120))
            XCTAssertFalse(later.showsPlaceholder)
            let checked = expectation(description: "async check")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { checked.fulfill() }
            wait(for: [checked], timeout: 5)
            XCTAssertTrue(later.showsPlaceholder)
            XCTAssertEqual(InlineStickerResourceState.isComplete(unknown.resource.id), false)

            InlineStickerResourceState.note(missing.resource.id, complete: true)
            XCTAssertFalse(InlineStickerItemLayer(account: context.account, file: missing, size: NSMakeSize(120, 120)).showsPlaceholder)
        }
    }
}
