import AppKit
import CoreText
import XCTest
import ColorPalette
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnStickerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, size: CGFloat = 13, width: CGFloat = 200, bigEmoji: Bool = false,
                      extra: [NSAttributedString.Key: Any] = [:]) -> TextViewLayout {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white]
        attributes.merge(extra) { _, added in added }
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: attributes))
        layout.measure(width: width, isBigEmoji: bigEmoji)
        return layout
    }

    private func image(color: CGFloat = 1) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: color, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func part(_ suffix: String, _ layout: TextViewLayout, at origin: CGPoint, slot: ChatLoomDrawnSticker.Slot, bigEmoji: Bool = false) -> ChatLoomDrawnSticker.Part {
        .init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: origin), slot: slot, bigEmoji: bigEmoji)
    }

    private func sticker(families: ChatLoomBubbleFamilies = .stickers, reactions: CGRect? = nil, shift: CGFloat = 0) throws -> ChatLoomDrawnSticker {
        let content = CGRect(x: 300, y: 4, width: 180, height: 180)
        let stamp = CGRect(x: 406, y: 162, width: 52, height: 18)
        var candidate = ChatLoomDrawnSticker(kind: .sticker, content: content)
        candidate.pill = .init(frame: stamp.offsetBy(dx: -content.minX, dy: -content.minY), color: .black.withAlphaComponent(0.2), blur: true)
        candidate.shift = shift
        candidate.parts = [part("d", text("14:30"), at: CGPoint(x: 412, y: 164), slot: .pill),
                           part("rh", text("Reply header"), at: CGPoint(x: 10, y: 6), slot: .box(0)),
                           part("n", text("Alice"), at: CGPoint(x: 10, y: 5), slot: .via(0))]
        candidate.marks = [.init(check: .init(image: try image(color: 0.4), frame: CGRect(x: 448, y: 167, width: 9, height: 7)), slot: .pill),
                           .init(check: .init(image: try image(color: 0.7), frame: CGRect(x: 110, y: 2, width: 8, height: 8)), slot: .box(0))]
        var box = ChatLoomDrawnSticker.Box(frame: CGRect(x: 174, y: 10, width: 120, height: 40), color: .white,
                                           tint: .systemBlue.withAlphaComponent(0.1), radius: .cornerRadius)
        box.bar = .init(image: try image(color: 0.2), frame: CGRect(x: 0, y: 0, width: 3, height: 40))
        box.inner = .init(frame: CGRect(x: 5, y: 0, width: 60, height: 24), color: .white)
        box.media = [.init(suffix: "", frame: CGRect(x: 0, y: 0, width: 120, height: 40)), .init(suffix: "g", frame: CGRect(x: 89, y: 5, width: 20, height: 20))]
        box.under = [.init(suffix: "", frame: CGRect(x: 0, y: 0, width: 120, height: 40))]
        candidate.boxes = [box]
        candidate.reactions = reactions
        candidate.regions = [(.media, content), (.status, stamp), (.reply, box.frame)]
        candidate.families = families
        return candidate
    }

    private func list(_ value: Value?) -> [Value] {
        value?.asList ?? []
    }

    private func sources(_ value: Value?) -> [String] {
        list(value).compactMap { entry in
            guard case let .record(record) = entry else { return nil }
            return record["s"]?.asString
        }
    }

    func testStickerFamiliesRoundTripAndStayInAll() {
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "stickers,dice,bigEmoji"), [.stickers, .dice, .bigEmoji])
        XCTAssertTrue(ChatLoomBubbleFamilies.all.isSuperset(of: [.stickers, .dice, .bigEmoji]))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: ChatLoomBubbleFamilies.all.list), .all)
        XCTAssertEqual(ChatLoomDrawnSticker.family(.sticker), .stickers)
        XCTAssertEqual(ChatLoomDrawnSticker.family(.dice), .dice)
        XCTAssertEqual(ChatLoomDrawnSticker.family(.bigEmoji), .bigEmoji)
    }

    func testStickerRecordRoutesPartsIntoPillReplyAndViaSlots() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let token = NSObject()
        let candidate = try sticker(shift: -32)
        scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .sticker(candidate))
        let row = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["d", "rh", "n"])
        XCTAssertEqual(row.families, .stickers)
        XCTAssertEqual(row.regions.map { $0.region }, [.media, .status, .reply])
        guard case let .record(record) = row.value else { return XCTFail("Missing sticker record") }
        XCTAssertEqual(record["sticker"], .bool(true))
        XCTAssertEqual(record["sx"], .double(-32))
        XCTAssertEqual(record["body"], .null)
        XCTAssertEqual(record["chrome"], .null)
        XCTAssertEqual(sources(record["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)7"])
        XCTAssertTrue(list(record["parts"]).isEmpty)
        XCTAssertTrue(list(record["emoji"]).isEmpty)
        XCTAssertTrue(list(record["under"]).isEmpty)
        XCTAssertEqual(record["bg"], .null)

        guard case let .record(pill) = record["pill"] else { return XCTFail("Missing pill") }
        XCTAssertEqual(pill["id"]?.asString, "\(ChatLoomDrawnSticker.pillPrefix)7")
        XCTAssertEqual(pill["ox"], .double(300))
        XCTAssertEqual(pill["x"], .double(106))
        XCTAssertEqual(pill["r"], .double(9))
        XCTAssertEqual(pill["nat"], .bool(true))
        guard case let .record(date) = list(pill["parts"]).first else { return XCTFail("Missing date") }
        XCTAssertEqual(date["x"], .double(112))
        guard case let .record(check) = list(pill["marks"]).first, let checkName = check["n"]?.asString else { return XCTFail("Missing check") }
        XCTAssertEqual(check["x"], .double(148))
        XCTAssertNotNil(scope.images.image(checkName))

        guard case let .record(box) = list(record["boxes"]).first else { return XCTFail("Missing reply box") }
        XCTAssertEqual(box["o"]?.asString, ChatLoomTextBubble.color(.systemBlue.withAlphaComponent(0.1)))
        XCTAssertEqual(box["ic"]?.asString, ChatLoomTextBubble.color(.white))
        XCTAssertEqual(box["ix"], .double(5))
        XCTAssertNotNil(box["bi"]?.asString)
        guard case let .record(header) = list(box["parts"]).first else { return XCTFail("Missing reply header") }
        XCTAssertEqual(header["x"], .double(10))
        XCTAssertEqual(header["y"], .double(6))
        guard case let .record(via) = list(box["vt"]).first else { return XCTFail("Missing via text") }
        XCTAssertEqual(via["y"], .double(5))
        guard case let .record(quote) = list(box["marks"]).first else { return XCTFail("Missing box mark") }
        XCTAssertEqual(quote["x"], .double(110))
        XCTAssertEqual(sources(box["media"]), ["\(ChatLoomDrawnSticker.patternSourcePrefix)7", "\(ChatLoomDrawnSticker.emojiSourcePrefix)7:g"])
        XCTAssertEqual(sources(box["under"]), ["\(ChatLoomDrawnSticker.starsSourcePrefix)7"])
        XCTAssertTrue(list(box["thumbs"]).isEmpty)
        XCTAssertTrue(list(box["sh"]).isEmpty)
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)
    }

    func testListModeRecordHasNoPill() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        var candidate = ChatLoomDrawnSticker(kind: .dice, content: CGRect(x: 60, y: 8, width: 120, height: 120))
        candidate.families = .dice
        let token = NSObject()
        scope.begin(token, key: 2, revision: 1, palette: palette, candidate: .sticker(candidate))
        let row = try XCTUnwrap(scope.registration(for: 2))
        guard case let .record(record) = row.value else { return XCTFail("Missing record") }
        XCTAssertEqual(record["pill"], .null)
        XCTAssertEqual(sources(record["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)2"])
        scope.end(token)
    }

    func testStickerFamilyOffAndReactionsDoNotCreateStickerMedia() throws {
        let palette = LoomTheme.light.identity
        var options = ChatLoomDrawnRows.Options(measures: true)
        options.families = ChatLoomBubbleFamilies.all.subtracting(.stickers)
        let off = ChatLoomDrawnRows(textOffset: 0, options: options)
        let first = NSObject()
        let candidate = try sticker()
        off.begin(first, key: 1, revision: 1, palette: palette, candidate: .sticker(candidate))
        XCTAssertNil(off.registration(for: 1))
        XCTAssertEqual(off.familyRejects, 1)

        let all = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        let reactions = try sticker(families: [.stickers, .reactions], reactions: CGRect(x: 300, y: 188, width: 90, height: 28))
        let second = NSObject()
        all.begin(second, key: 2, revision: 1, palette: palette, candidate: .sticker(reactions))
        XCTAssertNil(all.registration(for: 2))
        all.rowItem = { _ in nil }
        let third = NSObject()
        all.begin(third, key: 3, revision: 1, palette: palette, candidate: .sticker(reactions))
        let row = try XCTUnwrap(all.registration(for: 3))
        guard case let .record(record) = row.value else { return XCTFail("Missing media") }
        XCTAssertEqual(sources(record["media"]), ["\(ChatLoomDrawnSticker.mediaSourcePrefix)3"])
        XCTAssertNil(record["reactions"]?.asList)
        let size = NSSize(width: 20, height: 20)
        for source in ["\(ChatLoomDrawnSticker.mediaSourcePrefix)3", "\(ChatLoomDrawnSticker.emojiSourcePrefix)3:g",
                       "\(ChatLoomDrawnSticker.emojiSourcePrefix)3:b0", "\(ChatLoomDrawnSticker.patternSourcePrefix)3",
                       "\(ChatLoomDrawnSticker.starsSourcePrefix)3", "\(ChatLoomDrawnSticker.mediaSourcePrefix)9"] {
            XCTAssertNil(all.mediaControl(source: source, size: size), source)
        }
        withExtendedLifetime((first, second, third)) {}
    }

    func testBigEmojiLayoutShiftsEveryLineByTheLegacyDrawOffset() throws {
        let big = text("😀😎🎉", size: 40, bigEmoji: true)
        XCTAssertTrue(big.isBigEmoji)
        XCTAssertTrue(ChatLoomDrawnSticker.bigEmojiPlain(big))
        XCTAssertNil(ChatLoomTextBubble.hostLayout(big, drawingSize: big.layoutSize, paletteIdentity: 3))
        let host = try XCTUnwrap(ChatLoomDrawnSticker.bigEmojiLayout(big, drawingSize: big.layoutSize, paletteIdentity: 3))
        XCTAssertEqual(host.origins.map(\.y), big.lines.map { $0.frame.minY + ChatLoomDrawnSticker.bigEmojiLineShift })
        XCTAssertEqual(ChatLoomDrawnSticker.bigEmojiLineShift, -4)
        XCTAssertFalse(ChatLoomDrawnSticker.bigEmojiPlain(text("Plain")))
        let unknown = text("😀", size: 40, bigEmoji: true, extra: [NSAttributedString.Key("LoomTestUnknownAttribute"): 1])
        XCTAssertFalse(ChatLoomDrawnSticker.bigEmojiPlain(unknown))
        let marked = text("😀", size: 40, bigEmoji: true, extra: [TextInputAttributes.customEmoji: NSObject()])
        XCTAssertTrue(ChatLoomDrawnSticker.bigEmojiPlain(marked))
        XCTAssertNotNil(ChatLoomDrawnSticker.bigEmojiLayout(marked, drawingSize: marked.layoutSize, paletteIdentity: 3))
    }

    func testBigEmojiBodyAndCustomEmojiPlayersShareTheRow() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        let content = CGRect(x: 320, y: 6, width: 120, height: 60)
        var candidate = ChatLoomDrawnSticker(kind: .bigEmoji, content: content)
        candidate.pill = .init(frame: CGRect(x: 60, y: 46, width: 52, height: 18), color: .black.withAlphaComponent(0.2), blur: false)
        candidate.parts = [part("d", text("14:30"), at: CGPoint(x: 386, y: 54), slot: .pill),
                           part("t", text("😀😎", size: 40, bigEmoji: true), at: content.origin, slot: .row, bigEmoji: true)]
        candidate.emoji = [.init(suffix: "b1", frame: CGRect(x: 368, y: 8, width: 44, height: 44))]
        candidate.families = .bigEmoji
        XCTAssertFalse(candidate.hostsMedia)
        let token = NSObject()
        scope.begin(token, key: 4, revision: 1, palette: palette, candidate: .sticker(candidate))
        let row = try XCTUnwrap(scope.registration(for: 4))
        guard case let .record(record) = row.value, case let .list(spans) = record["body"], case let .record(span) = spans.first else {
            return XCTFail("Missing big emoji body")
        }
        XCTAssertEqual(span["host"]?.asString, row.registrations[1].id)
        XCTAssertEqual(record["bx"], .double(320))
        XCTAssertTrue(list(record["media"]).isEmpty)
        XCTAssertEqual(sources(record["emoji"]), ["\(ChatLoomDrawnSticker.emojiSourcePrefix)4:b1"])
        guard case let .record(emoji) = list(record["emoji"]).first else { return XCTFail("Missing emoji player") }
        XCTAssertEqual(emoji["x"], .double(368))
        XCTAssertEqual(emoji["w"], .double(44))
        scope.end(token)
    }

    func testEmbeddedTextPublishesEmojiPlayersInTheirOwnContainer() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        var candidate = ChatLoomDrawnSticker(kind: .sticker, content: CGRect(x: 300, y: 4, width: 180, height: 180))
        candidate.background = .red
        candidate.parts = [part("rm", text("Reply"), at: CGPoint(x: 10, y: 20), slot: .box(0)),
                           part("x", text("Only visible to you"), at: CGPoint(x: 300, y: 190), slot: .row)]
        candidate.parts[0].embedded = true
        candidate.parts[1].embedded = true
        candidate.emoji = [.init(suffix: "r0", frame: CGRect(x: 12, y: 20, width: 18, height: 18), slot: .box(0)),
                           .init(suffix: "x0", frame: CGRect(x: 302, y: 191, width: 14, height: 14), slot: .row)]
        candidate.marks = [.init(check: .init(image: try image(color: 0.5), frame: CGRect(x: 300, y: 188, width: 120, height: 20)), slot: .rowUnder)]
        var box = ChatLoomDrawnSticker.Box(frame: CGRect(x: 174, y: 10, width: 120, height: 40), color: .white, tint: nil, radius: .cornerRadius)
        let mask = try image(color: 0.9)
        box.shimmer = .init(frame: CGRect(x: 5, y: 19, width: 60, height: 16), mask: mask)
        candidate.boxes = [box]
        candidate.families = .stickers
        let token = NSObject()
        scope.begin(token, key: 6, revision: 1, palette: palette, candidate: .sticker(candidate))
        let row = try XCTUnwrap(scope.registration(for: 6))
        guard case let .record(record) = row.value, case let .record(published) = list(record["boxes"]).first else { return XCTFail("Missing box") }
        XCTAssertEqual(record["bg"]?.asString, ChatLoomTextBubble.color(.red))
        XCTAssertEqual(sources(record["emoji"]), ["\(ChatLoomDrawnSticker.emojiSourcePrefix)6:x0"])
        XCTAssertEqual(sources(published["media"]), ["\(ChatLoomDrawnSticker.emojiSourcePrefix)6:r0"])
        XCTAssertEqual(list(record["under"]).count, 1)
        XCTAssertEqual(list(record["parts"]).count, 1)
        guard case let .record(shimmer) = list(published["sh"]).first, let name = shimmer["n"]?.asString else { return XCTFail("Missing shimmer") }
        XCTAssertTrue(scope.images.image(name) === mask)
        XCTAssertEqual(shimmer["a"]?.asString, ChatLoomTextBubble.color(ChatLoomDrawnSticker.shimmerBase))
        XCTAssertEqual(shimmer["b"]?.asString, ChatLoomTextBubble.color(ChatLoomDrawnSticker.shimmerShine))
        XCTAssertEqual(shimmer["x"], .double(5))
        scope.end(token)
    }

    func testInteractiveTextsReachTheRegistrationInLegacyOrder() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        var candidate = ChatLoomDrawnSticker(kind: .bigEmoji, content: CGRect(x: 320, y: 6, width: 120, height: 60))
        let body = text("😀", size: 40, bigEmoji: true)
        let date = text("14:30")
        candidate.parts = [part("t", body, at: CGPoint(x: 320, y: 6), slot: .row, bigEmoji: true)]
        candidate.texts = [ChatLoomDrawnText(frame: CGRect(x: 320, y: 6, width: 60, height: 50), layout: body, role: .body),
                           ChatLoomDrawnText(frame: CGRect(x: 386, y: 54, width: 30, height: 14), layout: date, role: .time, selectable: false)]
        candidate.insertAnchor = 0.25
        candidate.animatesInsert = true
        candidate.families = .bigEmoji
        let token = NSObject()
        scope.begin(token, key: 5, revision: 1, palette: palette, candidate: .sticker(candidate))
        let row = try XCTUnwrap(scope.registration(for: 5))
        XCTAssertEqual(row.texts.map(\.role), [.body, .time])
        XCTAssertTrue(row.texts[0].layout === body)
        guard case let .record(record) = row.value else { return XCTFail("Missing record") }
        XCTAssertEqual(record["ax"], .double(0.25))
        XCTAssertEqual(record["ia"], .bool(true))
        scope.end(token)
    }

    func testCutoutStoryTextUsesThePlainEmbeddedPathAndTopRightCutoutsStayHosted() throws {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.gray]
        let story = TextViewLayout(NSAttributedString(string: "Story", attributes: attributes), maximumNumberOfLines: 1,
                                   cutout: TextViewCutout(topLeft: CGSize(width: 36, height: 18)))
        story.measure(width: 200)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(story), [.richText])
        XCTAssertTrue(ChatLoomDrawnSticker.embeddedPlain(story))
        let host = try XCTUnwrap(ChatLoomDrawnSticker.embeddedLayout(story, drawingSize: story.layoutSize, paletteIdentity: 1))
        XCTAssertEqual(host.origins.map(\.y), story.lines.map { $0.frame.minY })
        let right = TextViewLayout(NSAttributedString(string: "Story", attributes: attributes), maximumNumberOfLines: 1,
                                   cutout: TextViewCutout(topRight: CGSize(width: 36, height: 18)))
        right.measure(width: 200)
        XCTAssertFalse(ChatLoomDrawnSticker.embeddedPlain(right))
    }

    func testShimmerMaskIsCachedPerSourceImage() throws {
        let block = try image()
        let first = try XCTUnwrap(ChatLoomDrawnSticker.shimmerMask(block))
        XCTAssertTrue(ChatLoomDrawnSticker.shimmerMask(block) === first)
        XCTAssertFalse(first === block)
        XCTAssertEqual(first.width, block.width)
        XCTAssertEqual(first.height, block.height)
    }

    func testDrawnTemplateRoutesStickerRecordsToTheImportedModules() throws {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let loom = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let main = try String(contentsOf: loom.appendingPathComponent("chat.history.list.drawn.loom"), encoding: .utf8)
        XCTAssertTrue(main.contains("import \"./chat.history.drawn.sticker.loom\""))
        XCTAssertTrue(main.contains("b.sticker == true"))
        let module = try String(contentsOf: loom.appendingPathComponent("chat.history.drawn.sticker.loom"), encoding: .utf8)
        for field in ["import \"./chat.history.drawn.chrome.loom\"", "DrawnRowChrome(c: b.chrome,", "offset(x: b.sx)", "b.emoji", "b.pill",
                      "b.body", "b.bg", "b.under", "x.thumbs", "x.under", "x.vt", "x.media", "x.sh", "type: \"shimmer\"", "mask(image: g.n)",
                      "p.blur", "p.id", "zIndex(1)", "aboveNatives(p.nat)", "material: \"window\"", "Media(m.s)"] {
            XCTAssertTrue(module.contains(field), field)
        }
        let media = try XCTUnwrap(module.range(of: "for m in b.media"))
        let pill = try XCTUnwrap(module.range(of: "DrawnStickerPill(p: b.pill)"))
        XCTAssertLessThan(media.lowerBound, pill.lowerBound)
    }
}
