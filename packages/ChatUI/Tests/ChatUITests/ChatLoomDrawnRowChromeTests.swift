import AppKit
import InlineStickerLayer
import InputView
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomDrawnRowChromeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String) -> TelegramTextLayout {
        TelegramTextLayout(NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black]), width: 200)
    }

    private func image(color: CGFloat = 1) throws -> CGImage {
        try makeChatTestImage(CGSize(width: 24, height: 24), gray: color)
    }

    private func bubble(mask: CGImage) -> ChatLoomTextBubble {
        let body = text("Body"), time = text("14:30")
        return ChatLoomTextBubble(backdrop: ChatLoomBubbleBackdrop(frame: CGRect(x: 20, y: 3, width: 130, height: 48), fill: mask, mask: mask, slice: "slice 12 13 12 12", assetScale: 1),
                                  body: .init(body, drawingSize: body.layoutSize, origin: CGPoint(x: 28, y: 8)),
                                  time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 102, y: 31)), edit: nil, state: nil, read: nil)
    }

    private func chrome() throws -> ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome()
        let title = text("12 comments")
        chrome.parts = [.init(suffix: "cc0", text: .init(title, drawingSize: title.layoutSize, origin: CGPoint(x: 60, y: 60)))]
        chrome.marks = [.init(image: try image(color: 0.2), frame: CGRect(x: 100, y: 31, width: 12, height: 12))]
        chrome.clock = (frame: CGRect(x: 120, y: 31, width: 12, height: 12), face: try image(color: 0.3), hour: try image(color: 0.4), minute: try image(color: 0.5))
        chrome.share = (frame: CGRect(x: 160, y: 20, width: 31, height: 31), icon: try image(color: 0.6), fill: .black, blur: nil, radius: 15.5)
        chrome.hostedAvatars = [CGRect(x: 70, y: 4, width: 16, height: 16)]
        chrome.boxes = [.init(frame: CGRect(x: 20, y: 51, width: 130, height: 0.5), color: .gray, radius: 0, bar: nil)]
        chrome.families = [.sending, .share, .authorStatus, .comments]
        chrome.regions = [(.comments, CGRect(x: 20, y: 51, width: 130, height: 42))]
        return chrome
    }

    func testCommentsFooterStaysInsideTheBubbleBodyBesideTheTail() {
        let bubble = CGRect(x: 40, y: 10, width: 300, height: 120)
        let tail = ChatCompactRowGeometry.additionInset
        let data: ChatLoomDrawnRowChrome.Comments = (widths: [], titleSize: CGSize(width: 80, height: 16), peers: [], hasUnread: false, isLoading: false, drawBorder: true, bubbleMode: true, text: "2 Comments")
        var incoming = ChatLoomDrawnRowChrome(), outgoing = ChatLoomDrawnRowChrome()
        XCTAssertTrue(incoming.addComments(data, bubble: bubble, incoming: true))
        XCTAssertEqual(incoming.regions.last { $0.0 == .comments }?.1.minX, bubble.minX + tail)
        XCTAssertEqual(incoming.regions.last { $0.0 == .comments }?.1.maxX, bubble.maxX)
        XCTAssertEqual(incoming.comments?.bodyInset.leading, tail)
        XCTAssertEqual(incoming.comments?.bodyInset.trailing, 0)
        XCTAssertTrue(outgoing.addComments(data, bubble: bubble, incoming: false))
        XCTAssertEqual(outgoing.regions.last { $0.0 == .comments }?.1.minX, bubble.minX)
        XCTAssertEqual(outgoing.regions.last { $0.0 == .comments }?.1.maxX, bubble.maxX - tail)
    }

    func testChromeEncodingUnderMarksOverlaySpinnerTopicPressAndTextRoles() throws {
        let empty = ChatLoomDrawnRowChrome()
        XCTAssertTrue(empty.isEmpty && empty.value(key: 1, spans: [], names: ArraySlice<String>()) == .null)

        var chrome = try self.chrome()
        let overlay = CGRect(x: 13, y: 14, width: 15, height: 16)
        chrome.overlaySpinner = (frame: overlay, color: .green)
        chrome.under = [.init(image: try image(color: 0.7), frame: CGRect(x: 110, y: 9, width: 18, height: 18))]
        let topic = text("General")
        chrome.parts.append(.init(suffix: ChatLoomDrawnRowChrome.topicSuffix, text: .init(topic, drawingSize: topic.layoutSize, origin: CGPoint(x: 30, y: 8))))
        XCTAssertTrue(chrome.pictures[1] === chrome.under[0].image)
        guard case let .record(published) = chrome.value(key: 7, spans: chrome.parts.map { _ in .list([]) }, names: ArraySlice(chrome.pictures.indices.map { "i\($0)" })),
              let parts = published["parts"]?.asList, parts.count == 2,
              case let .record(comments) = parts[0], case let .record(chip) = parts[1],
              case let .record(psa)? = published["um"]?.asList?.first else { return XCTFail("Missing chrome fields") }
        XCTAssertEqual(published["ospin"], ChatLoomDrawnRecord.coloredRect(overlay, color: .green))
        XCTAssertEqual(psa["n"], .string("i1"))
        XCTAssertEqual(psa["x"], .double(110))
        XCTAssertNil(comments["ps"])
        XCTAssertEqual(chip["ps"], .double(1.03))
        XCTAssertEqual(chip["id"], .string(ChatLoomDrawnRowChrome.topicPressId(7)))

        var roles = ChatLoomDrawnRowChrome()
        let name = text("Alice"), date = text("14:30"), badge = text("admin")
        roles.stamp = CGRect(x: 300, y: 6, width: 40, height: 16)
        roles.parts = [.init(suffix: "ln", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 60, y: 6))),
                       .init(suffix: "lb", text: .init(badge, drawingSize: badge.layoutSize, origin: CGPoint(x: 120, y: 7))),
                       .init(suffix: "ld", text: .init(date, drawingSize: date.layoutSize, origin: CGPoint(x: 302, y: 8)))]
        XCTAssertEqual(roles.texts.map(\.role), [.name, .badge, .time])
        XCTAssertEqual(roles.texts.map(\.selectable), [true, true, false])
        XCTAssertEqual(roles.texts[2].frame, roles.stamp)
    }

    func testChromeLeaseRegistrationFamilyGatingAndControls() throws {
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
        guard case let .record(record) = row.value, case let .record(published) = record["chrome"],
              case let .record(mark)? = published["marks"]?.asList?.first, let markName = mark["n"]?.asString,
              case let .record(clock) = published["clock"], let hour = clock["hr"]?.asString,
              case let .record(share) = published["share"], let icon = share["i"]?.asString,
              case let .record(avatar)? = published["media"]?.asList?.first else { return XCTFail("Missing chrome") }
        XCTAssertTrue(scope.images.image(markName) === built.marks[0].image)
        XCTAssertTrue(scope.images.image(hour) === built.clock?.hour)
        XCTAssertTrue(scope.images.image(icon) === built.share?.icon)
        XCTAssertEqual(avatar["s"], .string("chatchrome:avatar:5"))
        XCTAssertEqual(scope.registry.count, 3)
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)

        let restricted = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: ChatLoomBubbleFamilies.all.subtracting(.sending)))
        let rejectedToken = NSObject()
        restricted.begin(rejectedToken, key: 6, revision: 1, palette: palette, candidate: .bubble(candidate))
        XCTAssertNil(restricted.registration(for: 6))
        XCTAssertEqual(restricted.familyRejects, 1)
        restricted.end(rejectedToken)

        var verification = ChatLoomDrawnRowChrome()
        verification.badges = [.init(region: .verification, frame: CGRect(x: 10, y: 4, width: 16, height: 16), artwork: .status(fileId: 123, file: nil, color: .blue))]
        let admitted = try XCTUnwrap(verification.admit(key: 4, prefix: "test", palette: palette, registry: scope.registry, images: scope.images))
        guard case let .record(vRec) = admitted.value, case let .record(badge)? = vRec["badges"]?.asList?.first else { return XCTFail("Missing badge") }
        XCTAssertEqual(badge["id"], .string("badge-verification-4"))
        XCTAssertTrue(ChatLoomDrawnInlineEmoji.isRegistered(try XCTUnwrap(badge["emoji"]?.asString)))
        XCTAssertEqual(vRec["media"]?.asList?.count, 0)
        for source in ["chatreactions:4", "chatchrome:status:4", "chatchrome:verify:4", "chatchrome:effect:4"] {
            XCTAssertNil(ChatLoomDrawnRowChrome.control(source: source, owner: scope, size: NSMakeSize(16, 16)))
        }
        XCTAssertEqual(ChatLoomDrawnRowChrome.pressId(.effect, key: 9), "badge-effect-9")
        XCTAssertEqual(ChatLoomDrawnRowChrome.source("avatar", key: 9), "chatchrome:avatar:9")
        XCTAssertTrue(ChatLoomDrawnChromeAvatars.owns("peer:12") && !ChatLoomDrawnChromeAvatars.owns("chatbubble.x.1"))
    }

    func testTopicChipDrawsWithTheRowAndItsRegionOpensTheTopic() throws {
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true))
        let sticker = InlineStickerItem(source: .attribute(TextInputTextCustomEmojiAttribute(fileId: 101, file: nil, emoji: "")))
        let string = NSMutableAttributedString(string: "🤡 Bugs and crashes", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.blue])
        string.addAttribute(TextInputAttributes.embedded, value: sticker, range: (string.string as NSString).range(of: "🤡"))
        let layout = TelegramTextLayout(string, width: 200, lineLimit: 2).selectable(alwaysStaticItems: true)
        let origin = CGPoint(x: 32, y: 9)
        var candidate = bubble(mask: try image())
        var chrome = ChatLoomDrawnRowChrome()
        chrome.parts = [.init(suffix: ChatLoomDrawnRowChrome.topicSuffix, text: .init(layout, drawingSize: layout.layoutSize, origin: origin))]
        chrome.families = [.topics, .richText]
        chrome.regions = [(.topic, CGRect(origin: origin, size: CGSize(width: layout.layoutSize.width, height: layout.layoutSize.height - 8)))]
        candidate.chrome = chrome
        candidate.families = chrome.families
        candidate.extras.regions += chrome.regions
        let token = NSObject()
        scope.begin(token, key: 7, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 7))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["t", "d", "ct"])
        XCTAssertEqual(scope.unsupportedRejects, 0)
        XCTAssertEqual(try XCTUnwrap(scope.registry.entry(row.registrations[2].id)?.layout).emojis.count, 1)
        XCTAssertEqual(scope.region(at: CGPoint(x: origin.x + 4, y: origin.y + 4), key: 7), .topic)
        scope.end(token)
    }
}
