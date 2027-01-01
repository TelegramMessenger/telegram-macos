@testable import ChatUI
import ChatCore; import TelegramCore
import InputTextView

func text(_ string: String) -> TelegramTextLayout {
    TelegramTextLayout(LoomCoreTextBackend.Label(string, font: .systemFont(ofSize: 13), color: LoomTheme.rgb(0)), width: 200)
}

final class ChatLoomDrawnRowChromeTests: ChatUITestCase {
    private let imageSize = CGSize(width: 24, height: 24)

    private func chrome() throws -> ChatLoomDrawnRowChrome {
        var chrome = ChatLoomDrawnRowChrome()
        let title = text("12 comments")
        chrome.parts = [.init(suffix: "cc0", text: .init(title, drawingSize: title.layoutSize, origin: CGPoint(x: 60, y: 60)))]
        chrome.marks = [.init(image: try makeChatTestImage(imageSize, gray: 0.2), frame: CGRect(x: 100, y: 31, width: 12, height: 12))]
        chrome.clock = (frame: CGRect(x: 120, y: 31, width: 12, height: 12), face: try makeChatTestImage(imageSize, gray: 0.3),
                        hour: try makeChatTestImage(imageSize, gray: 0.4), minute: try makeChatTestImage(imageSize, gray: 0.5))
        chrome.share = (frame: CGRect(x: 160, y: 20, width: 31, height: 31), icon: try makeChatTestImage(imageSize, gray: 0.6), fill: .black, blur: nil, radius: 15.5)
        let peer = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7)), firstName: "Alice")
        ChatCompactChrome.addAvatar(peer, message: nil, frame: CGRect(x: 70, y: 4, width: 16, height: 16), hosted: true, to: &chrome)
        chrome.boxes = [.init(frame: CGRect(x: 20, y: 51, width: 130, height: 0.5), color: PlatformColor(white: 0.5, alpha: 1), radius: 0, bar: nil)]
        chrome.families = [.sending, .share, .authorStatus, .comments]; return chrome
    }

    func testRegionsFollowTheDrawnChromeInBothDirectionsAndAfterResizing() throws {
        let tail = ChatCompactRowGeometry.additionInset, name = text("Alice"), badge = text("admin")
        let data: ChatLoomDrawnRowChrome.Comments = (widths: [], titleSize: CGSize(width: 80, height: 16), peers: [], hasUnread: false, isLoading: false, drawBorder: true, bubbleMode: true, text: "2 Comments", width: 80)
        let view = try ChatDecorationProbe.view("state c = nil\nstate h = false\nZStack(alignment: .topLeading) { BubbleChrome(c: c, hovered: h) }")
        for (incoming, width) in [(true, 300.0), (true, 220), (false, 300)] {
            let bubble = CGRect(x: 40, y: 10, width: width, height: 120), share = CGRect(x: bubble.maxX + 10, y: 90, width: 31, height: 31)
            var chrome = ChatLoomDrawnRowChrome()
            chrome.parts = [.init(suffix: "n", text: .init(name, drawingSize: name.layoutSize, origin: CGPoint(x: 52, y: 15)), region: .senderName),
                            .init(suffix: "b", text: .init(badge, drawingSize: badge.layoutSize, origin: CGPoint(x: 200, y: 15)), region: .adminBadge)]
            XCTAssertTrue(chrome.addComments(data, bubble: bubble, leading: incoming) && chrome.regions.isEmpty)
            chrome.addShare((frame: share, icon: try makeChatTestImage(imageSize, gray: 1), fill: .black, blur: nil, radius: 15.5))
            view.runtime.set("c", chrome.value(key: 7, spans: [name, badge].map { [["text": .string($0.value.string)]] }, names: ArraySlice(chrome.pictures.map { _ in "" })))
            func regions(hovered: Bool) -> [ChatLoomTextBubble.Region: CGRect] {
                view.runtime.set("h", .bool(hovered)); view.updateNow()
                var found: [ChatLoomTextBubble.Region: CGRect] = [:]
                for element in view.elements(where: { !$0.style.id.isEmpty }, limit: .max) { ChatLoomDrawnRowChrome.region(id: element.style.id, key: 7).map { found[$0] = view.rect(of: element) } }
                return found
            }
            XCTAssertEqual(Set(regions(hovered: false).keys), [.senderName, .adminBadge, .comments])
            let shown = regions(hovered: true)
            XCTAssertTrue(shown[.share] == share && shown[.senderName]?.origin == CGPoint(x: 52, y: 15) && shown[.adminBadge]?.origin == CGPoint(x: 200, y: 15))
            XCTAssertEqual(shown[.comments], CGRect(x: bubble.minX + (incoming ? tail : 0), y: bubble.maxY - 42, width: bubble.width - tail, height: 42))
        }
        let kept = try ChatDecorationProbe.view("state h = false\nBubbleChrome(c: [\"k\": 7, \"share\": [\"hide\": true, \"w\": 31, \"h\": 31]], hovered: h)", tokens: ["messageShareAlways": 1])
        XCTAssertNotNil(kept.element(id: "share-7"))
        kept.runtime.set("h", .null); kept.updateNow()
        XCTAssertNil(kept.element(id: "share-7"))
        XCTAssertTrue(ChatLoomDrawnRowChrome.region(id: "share-17", key: 7) == nil && ChatLoomDrawnRowChrome.region(id: "reply-info-7", key: 7) == .replyInfo && ChatLoomDrawnRowChrome.region(id: "badge-effect-7", key: 7) == .effect)
    }

    func testChromeEncodingUnderMarksOverlaySpinnerRegionsAndTextRoles() throws {
        let empty = ChatLoomDrawnRowChrome()
        XCTAssertTrue(empty.isEmpty && empty.value(key: 1, spans: [], names: ArraySlice<String>()) == .null)

        var chrome = try self.chrome()
        let overlay = CGRect(x: 13, y: 14, width: 15, height: 16)
        chrome.overlaySpinner = (frame: overlay, color: PlatformColor(0x00ff00))
        chrome.under = [.init(image: try makeChatTestImage(imageSize, gray: 0.7), frame: CGRect(x: 110, y: 9, width: 18, height: 18))]
        let author = text("Alice")
        chrome.parts.append(.init(suffix: "n", text: .init(author, drawingSize: author.layoutSize, origin: CGPoint(x: 30, y: 8)), region: .senderName))
        XCTAssertTrue(chrome.pictures[1] === chrome.under[0].image)
        guard case let .record(published) = chrome.value(key: 7, spans: chrome.parts.map { _ in .list([]) }, names: ArraySlice(chrome.pictures.indices.map { "i\($0)" })),
              let parts = published["parts"]?.asList, parts.count == 2,
              case let .record(comments) = parts[0], case let .record(title) = parts[1],
              case let .record(psa)? = published["um"]?.asList?.first else { return XCTFail("Missing chrome fields") }
        XCTAssertEqual(published["ospin"], ChatLoomDrawnRecord.coloredRect(overlay, color: PlatformColor(0x00ff00)))
        XCTAssertEqual(psa["n"], .string("i1"))
        XCTAssertEqual(psa["x"], .double(110))
        XCTAssertTrue(published["k"] == .int(7) && comments["r"] == nil && title["r"] == .string("senderName"))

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
        let mask = try makeChatTestImage(imageSize, gray: 1)
        let body = text("Body"), time = text("14:30"), built = try chrome()
        let candidate = ChatLoomTextBubble(backdrop: .init(frame: CGRect(x: 20, y: 3, width: 130, height: 48), fill: mask, mask: mask, slice: "slice 12 13 12 12", assetScale: 1),
                                           body: .init(body, drawingSize: body.layoutSize, origin: CGPoint(x: 28, y: 8)),
                                           time: .init(time, drawingSize: time.layoutSize, origin: CGPoint(x: 102, y: 31)),
                                           state: nil, read: nil, families: built.families, chrome: built)
        scope.begin(token, key: 5, revision: 1, palette: palette, candidate: .bubble(candidate))
        let row = try XCTUnwrap(scope.registration(for: 5))
        XCTAssertEqual(row.registrations.map { $0.id.components(separatedBy: ".").last }, ["t", "d", "cc0"])
        guard case let .record(record) = row.value, case let .record(published) = record["chrome"],
              case let .record(mark)? = published["marks"]?.asList?.first, let markName = mark["n"]?.asString,
              case let .record(clock) = published["clock"], let hour = clock["hr"]?.asString,
              case let .record(share) = published["share"], let icon = share["i"]?.asString,
              case let .record(avatar) = published["sender"] else { return XCTFail("Missing chrome") }
        XCTAssertTrue(scope.images.image(markName) === built.marks[0].image)
        XCTAssertTrue(scope.images.image(hour) === built.clock?.hour)
        XCTAssertTrue(scope.images.image(icon) === built.share?.icon)
        XCTAssertEqual(avatar["image"], .string(try XCTUnwrap(built.sender).avatar.name))
        XCTAssertTrue(avatar["key"] == .int(5) && avatar["size"] == .double(16))
        XCTAssertEqual(scope.registry.count, 3)
        XCTAssertTrue([markName, hour, icon].allSatisfy(scope.images.isReferenced))
        scope.end(token)
        XCTAssertEqual(scope.registry.count, 0)
        XCTAssertEqual(scope.images.referenced, 0)

        let restricted = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: ChatLoomBubbleFamilies.all.subtracting(.sending)))
        let rejectedToken = NSObject()
        restricted.begin(rejectedToken, key: 6, revision: 1, palette: palette, candidate: .bubble(candidate))
        XCTAssertNil(restricted.registration(for: 6))
        XCTAssertEqual(restricted.familyRejects, 1)
        restricted.end(rejectedToken)

        var verification = ChatLoomDrawnRowChrome()
        verification.badges = [.init(region: .verification, frame: CGRect(x: 10, y: 4, width: 16, height: 16), artwork: .status(fileId: 123, file: nil, color: PlatformColor(0x0000ff)))]
        let source = ChatHistoryMediaModeTests.StickerSource(), previous = FrameSource.shared
        _ = scope.inlineEmoji.attach(context: try ChatHistoryMediaModeTests().sharedCardAccount(), fallback: nil)
        FrameSource.install(source); scope.images.beginScope()
        defer { _ = scope.images.endScope(); FrameSource.install(previous) }
        let admitted = try XCTUnwrap(verification.admit(key: 4, prefix: "test", palette: palette, registry: scope.registry, images: scope.images))
        guard case let .record(vRec) = admitted.value, case let .record(badge)? = vRec["badges"]?.asList?.first else { return XCTFail("Missing badge") }
        XCTAssertEqual(badge["id"], .string("badge-verification-4"))
        XCTAssertEqual(badge["emoji"]?.asString?.components(separatedBy: ":").dropFirst().first, try XCTUnwrap(scope.images.frameRegistrations.last).key)
        XCTAssertNil(vRec["sender"])
        for source in ["chatreactions:4", "chatchrome:status:4", "chatchrome:verify:4", "chatchrome:effect:4"] {
            XCTAssertNil(ChatLoomAvatarVideo.make(source) { _ in nil })
        }
        XCTAssertEqual(ChatLoomDrawnRowChrome.pressId(.effect, key: 9), "badge-effect-9")
        XCTAssertTrue(ChatLoomDrawnRows.hostsLayer("layer:sender:9:peer:7"))
        XCTAssertTrue(ChatLoomDrawnChromeAvatars().owns("peer:12") && !ChatLoomDrawnChromeAvatars().owns("chatbubble.x.1"))
    }
}
