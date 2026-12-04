import AppKit
import XCTest
import ChatModeTypes
import InlineStickerLayer
import InputView
import LoomCore
import LoomUI
import TelegramTheme
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnRowChromeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String) -> TextViewLayout {
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]))
        layout.measure(width: 200)
        return layout
    }

    private func image(color: CGFloat = 1) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: color, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func bubble(mask: CGImage) -> ChatLoomTextBubble {
        let body = text("Body")
        let time = text("14:30")
        return ChatLoomTextBubble(backdrop: ChatLoomBubbleBackdrop(frame: CGRect(x: 20, y: 3, width: 130, height: 48), fill: mask, mask: mask,
                                                                    slice: "slice 12 13 12 12", assetScale: 1),
                                  body: .init(body, drawingSize: body.layoutSize, origin: CGPoint(x: 28, y: 8)),
                                  time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 102, y: 31)),
                                  edit: nil, state: nil, read: nil)
    }

    private func chrome() throws -> ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome()
        let title = text("12 comments")
        chrome.parts = [.init(suffix: "cc0", text: .init(title, drawingSize: title.layoutSize, origin: CGPoint(x: 60, y: 60)))]
        chrome.marks = [.init(image: try image(color: 0.2), frame: CGRect(x: 100, y: 31, width: 12, height: 12))]
        chrome.clock = .init(frame: CGRect(x: 120, y: 31, width: 12, height: 12), face: try image(color: 0.3), hour: try image(color: 0.4), minute: try image(color: 0.5))
        chrome.share = .init(frame: CGRect(x: 160, y: 20, width: 31, height: 31), icon: try image(color: 0.6), fill: .black, blur: nil, radius: 15.5)
        chrome.media = [.init(kind: "avatar", frame: CGRect(x: 70, y: 4, width: 16, height: 16))]
        chrome.boxes = [.init(frame: CGRect(x: 20, y: 51, width: 130, height: 0.5), color: .gray, radius: 0, bar: nil)]
        chrome.families = [.sending, .share, .authorStatus, .comments]
        chrome.regions = [(.comments, CGRect(x: 20, y: 51, width: 130, height: 42))]
        return chrome
    }

    func testCommentsFooterStaysInsideTheBubbleBodyBesideTheTail() {
        let bubble = CGRect(x: 40, y: 10, width: 300, height: 120)
        let tail = ChatCompactRowGeometry.additionInset
        let data = ChatLoomDrawnRowChrome.Comments(titles: [], titleSize: CGSize(width: 80, height: 16), peers: [], hasUnread: false, isLoading: false,
                                                    drawBorder: true, bubbleMode: true, text: "2 Comments")
        var incoming = ChatLoomDrawnRowChrome()
        XCTAssertTrue(incoming.addComments(data, bubble: bubble, incoming: true))
        let incomingRegion = incoming.regions.last { $0.0 == .comments }?.1
        XCTAssertEqual(incomingRegion?.minX, bubble.minX + tail)
        XCTAssertEqual(incomingRegion?.maxX, bubble.maxX)
        XCTAssertEqual(incoming.boxes.first?.frame.minX, bubble.minX + tail)
        XCTAssertEqual(incoming.boxes.first?.frame.maxX, bubble.maxX)
        var outgoing = ChatLoomDrawnRowChrome()
        XCTAssertTrue(outgoing.addComments(data, bubble: bubble, incoming: false))
        let outgoingRegion = outgoing.regions.last { $0.0 == .comments }?.1
        XCTAssertEqual(outgoingRegion?.minX, bubble.minX)
        XCTAssertEqual(outgoingRegion?.maxX, bubble.maxX - tail)
    }

    func testChromeFamilyNamesRoundTripAndAreOnByDefault() {
        let families: ChatLoomBubbleFamilies = [.secret, .sending, .authorStatus, .effects, .avatars, .share, .psa, .comments, .via, .listMode, .topics, .factCheck, .sideAction]
        XCTAssertEqual(families, .chrome)
        XCTAssertTrue(ChatLoomBubbleFamilies.all.isSuperset(of: .chrome))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "sending,authorStatus"), [.sending, .authorStatus])
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "chrome"), .chrome)
        XCTAssertEqual(ChatLoomBubbleFamilies(list: ChatLoomBubbleFamilies.chrome.list), .chrome)
        XCTAssertTrue(ChatLoomBubbleFamilies.chrome.isDisjoint(with: [.gradient, .links, .entities, .groups, .headers, .reactions, .status]))
    }

    func testEmptyChromePublishesNull() {
        let chrome = ChatLoomDrawnRowChrome()
        XCTAssertTrue(chrome.isEmpty)
        XCTAssertEqual(chrome.value(key: 1, spans: [], names: ArraySlice<String>()), .null)
    }

    func testChromeRegistersItsTextsAndImagesWithTheBubbleAndReleasesThemTogether() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let token = NSObject()
        var candidate = bubble(mask: try image())
        let built = try chrome()
        candidate.chrome = built
        candidate.families = built.families
        scope.begin(token, key: 5, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 5))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["t", "d", "cc0"])
        XCTAssertTrue(row.registrations[2].id.contains(".c."))
        guard case let .record(record) = row.value, case let .record(published) = record["chrome"] else { return XCTFail("Missing chrome record") }
        XCTAssertEqual(published["sx"], .double(0))
        let parts = try XCTUnwrap(published["parts"]?.asList)
        guard case let .record(part) = parts.first, case let .list(spans) = part["s"], case let .record(span) = spans.first else {
            return XCTFail("Missing comments title span")
        }
        XCTAssertEqual(span["host"]?.asString, row.registrations[2].id)
        let marks = try XCTUnwrap(published["marks"]?.asList)
        guard case let .record(mark) = marks.first, let markName = mark["n"]?.asString else { return XCTFail("Missing failed mark") }
        XCTAssertTrue(scope.images.image(markName) === built.marks[0].image)
        guard case let .record(clock) = published["clock"], let hour = clock["hr"]?.asString else { return XCTFail("Missing clock") }
        XCTAssertTrue(scope.images.image(hour) === built.clock?.hour)
        guard case let .record(share) = published["share"], let icon = share["i"]?.asString else { return XCTFail("Missing share") }
        XCTAssertTrue(scope.images.image(icon) === built.share?.icon)
        XCTAssertEqual(share["w"], .double(31))
        let media = try XCTUnwrap(published["media"]?.asList)
        guard case let .record(avatar) = media.first else { return XCTFail("Missing avatar media") }
        XCTAssertEqual(avatar["s"]?.asString, "chatchrome:avatar:5")
        XCTAssertEqual(scope.registry.count, 3)
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)
    }

    func testUnderMarksPublishAfterTheMarksWithTheRowShiftInTheirX() throws {
        var chrome = try chrome()
        chrome.under = [.init(image: try image(color: 0.7), frame: CGRect(x: 110, y: 9, width: 18, height: 18))]
        chrome.shift = -32
        let pictures = chrome.pictures
        XCTAssertTrue(pictures[1] === chrome.under[0].image)
        let names = ArraySlice(pictures.indices.map { "i\($0)" })
        guard case let .record(published) = chrome.value(key: 4, spans: [.list([])], names: names) else { return XCTFail("Missing chrome record") }
        let marks = try XCTUnwrap(published["marks"]?.asList)
        let under = try XCTUnwrap(published["um"]?.asList)
        guard case let .record(mark) = marks.first, case let .record(psa) = under.first else { return XCTFail("Missing marks") }
        XCTAssertEqual(mark["n"]?.asString, "i0")
        XCTAssertEqual(psa["n"]?.asString, "i1")
        XCTAssertEqual(psa["x"], .double(78))
        XCTAssertEqual(psa["y"], .double(9))
        XCTAssertEqual(mark["x"], .double(100))
        var only = ChatLoomDrawnRowChrome()
        only.under = chrome.under
        XCTAssertFalse(only.isEmpty)
    }

    func testOnlyTheTopicChipPartCarriesThePressScaleAndItsRowId() throws {
        var chrome = try chrome()
        let topic = text("General")
        chrome.parts.append(.init(suffix: ChatLoomDrawnRowChrome.topicSuffix, text: .init(topic, drawingSize: topic.layoutSize, origin: CGPoint(x: 30, y: 8))))
        let names = ArraySlice(chrome.pictures.indices.map { "i\($0)" })
        guard case let .record(published) = chrome.value(key: 7, spans: chrome.parts.map { _ in .list([]) }, names: names) else { return XCTFail("Missing chrome record") }
        let parts = try XCTUnwrap(published["parts"]?.asList)
        guard parts.count == 2, case let .record(comments) = parts[0], case let .record(chip) = parts[1] else { return XCTFail("Missing parts") }
        XCTAssertNil(comments["ps"])
        XCTAssertNil(comments["id"])
        XCTAssertEqual(chip["ps"], .double(1.03))
        XCTAssertEqual(chip["id"]?.asString, "ct7")
        XCTAssertEqual(ChatLoomDrawnRowChrome.topicPressId(7), "ct7")
    }

    func testChromeFamiliesOutsideTheOptionsKeepTheRowHosted() throws {
        let palette = LoomTheme.light.identity
        var options = ChatLoomDrawnRows.Options(measures: true)
        options.families = ChatLoomBubbleFamilies.all.subtracting(.sending)
        let scope = ChatLoomDrawnRows(textOffset: 0, options: options)
        let token = NSObject()
        var candidate = bubble(mask: try image())
        let built = try chrome()
        candidate.chrome = built
        candidate.families = built.families
        scope.begin(token, key: 6, revision: 1, palette: palette, candidate: .bubble(candidate))
        XCTAssertNil(scope.registration(for: 6))
        XCTAssertEqual(scope.familyRejects, 1)
        scope.end(token)
    }

    func testTextRolesFollowTheLegacyPieces() {
        var chrome = ChatLoomDrawnRowChrome()
        let name = text("Alice")
        let date = text("14:30")
        let badge = text("admin")
        chrome.stamp = CGRect(x: 300, y: 6, width: 40, height: 16)
        chrome.parts = [.init(suffix: "ln", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 60, y: 6))),
                        .init(suffix: "lb", text: .init(badge, drawingSize: badge.layoutSize, origin: CGPoint(x: 120, y: 7))),
                        .init(suffix: "ld", text: .init(date, drawingSize: date.layoutSize, origin: CGPoint(x: 302, y: 8)))]
        let texts = chrome.texts
        XCTAssertEqual(texts.map(\.role), [.name, .badge, .time])
        XCTAssertEqual(texts.map(\.selectable), [true, true, false])
        XCTAssertEqual(texts[2].frame, chrome.stamp)
        XCTAssertTrue(texts[0].layout === name)
    }

    func testVerificationPublishesInlineArtworkWithNoChromeMedia() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0)
        var chrome = ChatLoomDrawnRowChrome()
        chrome.badges = [.init(region: .verification, frame: CGRect(x: 10, y: 4, width: 16, height: 16),
                               artwork: .status(fileId: 123, file: nil, color: .blue))]
        let admitted = try XCTUnwrap(chrome.admit(key: 4, prefix: "test", palette: LoomTheme.light.identity,
                                                  registry: scope.registry, images: scope.images))
        guard case let .record(value) = admitted.value, case let .record(badge) = value["badges"]?.asList?.first else {
            return XCTFail("Missing drawn verification")
        }
        XCTAssertEqual(badge["id"]?.asString, "badge-verification-4")
        XCTAssertTrue(ChatLoomDrawnInlineEmoji.isRegistered(try XCTUnwrap(badge["emoji"]?.asString)))
        XCTAssertEqual(value["media"]?.asList?.count, 0)
    }

    func testOnlyChromeSourcesReachTheChromeControls() {
        let scope = ChatLoomDrawnRows(textOffset: 0)
        XCTAssertNil(ChatLoomDrawnRowChrome.control(source: "chatreactions:4", owner: scope, size: NSMakeSize(16, 16)))
        XCTAssertNil(ChatLoomDrawnRowChrome.control(source: "chatchrome:status:4", owner: scope, size: NSMakeSize(16, 16)))
        XCTAssertNil(ChatLoomDrawnRowChrome.control(source: "chatchrome:verify:4", owner: scope, size: NSMakeSize(16, 16)))
        XCTAssertNil(ChatLoomDrawnRowChrome.control(source: "chatchrome:effect:4", owner: scope, size: NSMakeSize(16, 16)))
        XCTAssertEqual(ChatLoomDrawnRowChrome.pressId(.effect, key: 9), "badge-effect-9")
        XCTAssertEqual(ChatLoomDrawnRowChrome.source("avatar", key: 9), "chatchrome:avatar:9")
        XCTAssertTrue(ChatLoomDrawnChromeAvatars.owns("peer:12"))
        XCTAssertTrue(ChatLoomDrawnChromeAvatars.owns("peerContent:22:3:1:12"))
        XCTAssertFalse(ChatLoomDrawnChromeAvatars.owns("chatbubble.x.1"))
    }

    func testFactCheckMaskIsCachedPerSizeAndFadesOnlyTheTrailingThirdBelowTheClip() throws {
        let size = NSMakeSize(120, 60)
        let mask = try XCTUnwrap(ChatLoomDrawnRowChrome.factCheckMask(size: size))
        XCTAssertTrue(ChatLoomDrawnRowChrome.factCheckMask(size: size) === mask)
        XCTAssertFalse(ChatLoomDrawnRowChrome.factCheckMask(size: NSMakeSize(121, 60)) === mask)
        XCTAssertEqual(mask.backingSize, size)
    }

    private func topicText(_ title: String, fileId: Int64 = 101) -> TextViewLayout {
        let sticker = InlineStickerItem(source: .attribute(TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: "")))
        let string = NSMutableAttributedString(string: "🤡 " + title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.blue])
        string.addAttribute(TextInputAttributes.embedded, value: sticker, range: (string.string as NSString).range(of: "🤡"))
        let layout = TextViewLayout(string, maximumNumberOfLines: 2, alignment: .left, alwaysStaticItems: true)
        layout.measure(width: 200)
        layout.generateAutoBlock(backgroundColor: NSColor.blue.withAlphaComponent(0.2), minusHeight: 0, yInset: 1)
        return layout
    }

    private func topicCandidate(_ suffix: String, layout: TextViewLayout, origin: CGPoint) throws -> ChatLoomTextBubble {
        var candidate = bubble(mask: try image())
        var chrome = ChatLoomDrawnRowChrome()
        chrome.parts = [.init(suffix: suffix, text: .init(layout, drawingSize: layout.layoutSize, origin: origin))]
        chrome.families = [.topics, .richText]
        chrome.regions = [(.topic, CGRect(origin: origin, size: CGSize(width: layout.layoutSize.width, height: layout.layoutSize.height - 8)))]
        candidate.chrome = chrome
        candidate.families = chrome.families
        candidate.extras.regions += chrome.regions
        return candidate
    }

    func testTopicChipHostsItsIconAtTheLegacyRectWithThePill() throws {
        let layout = topicText("Release notes")
        let embedded = layout.embeddedItems.filter { $0.rect.width > 0 }
        XCTAssertFalse(embedded.isEmpty)
        XCTAssertTrue(layout.hasBlock)
        XCTAssertEqual(ChatLoomTextBubble.textFamilies(layout), .richText)
        ChatLoomDrawnHostText.setLegacy(ChatLoomDrawnRowChrome.topicLegacy(tag: nil), for: layout)
        let emojis = ChatLoomDrawnHostText.emojis(layout, fold: nil)
        XCTAssertEqual(emojis.map { $0.rect }, embedded.map { $0.rect.insetBy(dx: 2, dy: 2).offsetBy(dx: 6, dy: 2) })
        XCTAssertTrue(emojis.allSatisfy { $0.id.hasPrefix("chathost:e:101:") })
        XCTAssertNotNil(try XCTUnwrap(ChatLoomDrawnTextPainter.make(layout, fold: nil)).fill)
        ChatLoomDrawnHostText.setLegacy(ChatLoomDrawnRowChrome.topicLegacy(tag: "#123456ff"), for: layout)
        let tagged = ChatLoomDrawnHostText.emojis(layout, fold: nil)
        XCTAssertTrue(tagged.allSatisfy { $0.id.hasSuffix(":#123456ff") })
        XCTAssertNotEqual(tagged.map { $0.id }, emojis.map { $0.id })
        ChatLoomDrawnHostText.setLegacy(nil, for: layout)
    }

    func testTopicChipDrawsWithTheRowAndItsRegionOpensTheTopic() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let token = NSObject()
        let layout = topicText("Bugs and crashes")
        ChatLoomDrawnHostText.setLegacy(ChatLoomDrawnRowChrome.topicLegacy(tag: nil), for: layout)
        let origin = CGPoint(x: 32, y: 9)
        let candidate = try topicCandidate(ChatLoomDrawnRowChrome.topicSuffix, layout: layout, origin: origin)
        scope.begin(token, key: 7, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["t", "d", "ct"])
        XCTAssertEqual(scope.unsupportedRejects, 0)
        let host = try XCTUnwrap(scope.registry.entry(row.registrations[2].id)?.layout)
        XCTAssertEqual(host.emojis.map { $0.rect }, ChatLoomDrawnHostText.emojis(layout, fold: nil).map { $0.rect })
        XCTAssertNotNil(host.decoration)
        guard case let .record(record) = row.value, case let .record(published) = record["chrome"],
              case let .record(part)? = published["parts"]?.asList?.first else { return XCTFail("Missing topic chip part") }
        XCTAssertEqual(part["x"], .double(32))
        XCTAssertEqual(part["y"], .double(9))
        XCTAssertEqual(scope.region(at: CGPoint(x: origin.x + 4, y: origin.y + 4), key: 7), .topic)
        scope.end(token)
        ChatLoomDrawnHostText.setLegacy(nil, for: layout)
    }

    func testRichChromePartsOtherThanTheTopicChipStayHostedAndAreCounted() throws {
        let palette = LoomTheme.light.identity
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let token = NSObject()
        let candidate = try topicCandidate("cc0", layout: topicText("Design"), origin: CGPoint(x: 32, y: 9))
        scope.begin(token, key: 8, revision: 1, palette: palette, candidate: .bubble(candidate))
        XCTAssertNil(scope.registration(for: 8))
        XCTAssertEqual(scope.unsupportedRejects, 1)
        XCTAssertEqual(scope.familyRejects, 0)
        scope.end(token)
    }

    func testSideActionSegmentsUseTheLegacyWidths() {
        let ready = ChatCustomSideAction.Button(symbol: "doc.on.doc", state: .ready, label: "Copy", invoke: {})
        let working = ChatCustomSideAction.Button(symbol: "square.and.pencil", state: .working, label: "Edit", invoke: {})
        let action = ChatCustomSideAction(buttons: [ready, working])
        let widths = action.buttons.map(ChatLoomDrawnRowChrome.sideActionSegmentWidth)
        XCTAssertEqual(ChatLoomDrawnRowChrome.sideActionSize(action), CGSize(width: max(32, widths.reduce(0, +)), height: 32))
        XCTAssertEqual(widths[0], ceil(14 * 2 + 16 + 6 + ("Copy" as NSString).size(withAttributes: [.font: NSFont.medium(.text)]).width))
    }
}
