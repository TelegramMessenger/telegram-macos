import CoreGraphics
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StoryInputFlowTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func document() throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewer.input.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
    }

    private func runtime(strings: [String: String] = [:]) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try document(), environment: DefaultEnvironment(strings: strings), lazy: false, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x + element.style.offsetX, dy: origin.y + element.style.offsetY)
    }

    private func update(_ runtime: LoomRuntime, kind: String, notice: CGSize = .zero) {
        _ = runtime.handle("update", [.record([
            "kind": .string(kind),
            "notice": .record(["w": .double(Double(notice.width)), "h": .double(Double(notice.height))]),
        ])])
        _ = runtime.flush()
    }

    func testDocumentMetaIsPassiveAndClear() throws {
        let document = try document()
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))
        XCTAssertEqual(document.meta["background"], .string("clear"))
    }

    func testReplyUnavailableLabelIsLocalizedPassiveAndCenteredOnResize() throws {
        let text = "Réponses indisponibles"
        let runtime = try runtime(strings: ["Story.NoReplyInput.NoReply": text])
        update(runtime, kind: "unavailable")
        let root = try XCTUnwrap(runtime.root)
        let label = try XCTUnwrap(element("unavailable", in: root))
        XCTAssertEqual(label.kind, .text)
        XCTAssertEqual(label.style.text, text)
        XCTAssertNil(label.style.onTap)
        XCTAssertNil(element("notice", in: root))

        let engine = LayoutEngine(measurer: FixedMeasurer())
        for width: CGFloat in [240, 332, 333] {
            engine.layout(root, in: CGSize(width: width, height: 30))
            let frame = frameInRoot(label)
            XCTAssertEqual(frame.minX, round((width - frame.width) / 2))
            XCTAssertEqual(frame.minY, round((30 - frame.height) / 2))
        }
    }

    func testPremiumNoticeSlotHasMeasuredSizeAndIsCentered() throws {
        let runtime = try runtime()
        update(runtime, kind: "premium", notice: CGSize(width: 180, height: 24))
        let root = try XCTUnwrap(runtime.root)
        let notice = try XCTUnwrap(element("notice", in: root))
        XCTAssertEqual(notice.kind, .media)
        XCTAssertEqual(notice.style.image, "storyInput:notice")
        XCTAssertNil(element("unavailable", in: root))

        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(root, in: CGSize(width: 332, height: 30))
        let frame = frameInRoot(notice)
        XCTAssertEqual(frame.size, CGSize(width: 180, height: 24))
        XCTAssertEqual(frame.minX, round((332 - 180) / 2))
        XCTAssertEqual(frame.minY, round((30 - 24) / 2))
    }

    private func mine(avatars: String = "", avatarsW: Double = 0, likes: Int = 0) -> Value {
        func icon(_ name: String, _ w: Double, _ h: Double) -> Value {
            .record(["name": .string("storyInput:icon:" + name), "w": .double(w), "h": .double(h)])
        }
        return .record([
            "kind": .string("mine"),
            "notice": .record(["w": .double(0), "h": .double(0)]),
            "mine": .record([
                "hasStory": .bool(true),
                "seenCount": .int(12),
                "avatars": .string(avatars),
                "avatarsW": .double(avatarsW),
                "reactedCount": .int(likes),
                "more": icon("more", 18, 4),
                "delete": icon("delete", 18, 20),
                "likeIcon": icon("likeCount", 11, 10),
            ]),
        ])
    }

    func testMineBarPlacesActionsFromTheTrailingEdgeAndViewsFromTheLeading() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [mine(avatars: "storyInput:seen:1", avatarsW: 58, likes: 3)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(root, in: CGSize(width: 332, height: 30))

        let delete = frameInRoot(try XCTUnwrap(element("mine.delete", in: root)))
        let more = frameInRoot(try XCTUnwrap(element("mine.more", in: root)))
        XCTAssertEqual(delete.size, CGSize(width: 24, height: 24))
        XCTAssertEqual(delete.maxX, 332 - 16)
        XCTAssertEqual(delete.minY, 3)
        XCTAssertEqual(more.size, CGSize(width: 24, height: 24))
        XCTAssertEqual(more.maxX, delete.minX - 10)
        XCTAssertEqual(more.minY, 3)

        let views = frameInRoot(try XCTUnwrap(element("mine.views", in: root)))
        let avatars = frameInRoot(try XCTUnwrap(element("mine.avatars", in: root)))
        let text = frameInRoot(try XCTUnwrap(element("mine.viewsText", in: root)))
        let likes = frameInRoot(try XCTUnwrap(element("mine.likes", in: root)))
        XCTAssertEqual(views.minX, 16)
        XCTAssertEqual(views.height, 30)
        XCTAssertEqual(avatars.minX, 16)
        XCTAssertEqual(avatars.size, CGSize(width: 58, height: 24))
        XCTAssertEqual(text.minX, avatars.maxX + 5)
        XCTAssertEqual(likes.minX, text.maxX + 5)
    }

    func testMineBarWithoutAvatarsOrLikesStartsWithTheViewsText() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [mine()])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(root, in: CGSize(width: 332, height: 30))
        XCTAssertNil(element("mine.avatars", in: root))
        XCTAssertNil(element("mine.likes", in: root))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("mine.viewsText", in: root))).minX, 16)
    }

    func testMineBarReservesAvatarSpaceBeforeTheImageArrives() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [mine(avatars: "", avatarsW: 47)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(root, in: CGSize(width: 332, height: 30))
        XCTAssertNil(element("mine.avatars", in: root))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("mine.viewsText", in: root))).minX, 16 + 47 + 5)
    }

    func testMineBarTapsEmitTheirEventsAndOnlyViewsAndMoreAnswerAMenu() throws {
        let sink = Sink()
        let runtime = try runtime()
        runtime.delegate = sink
        _ = runtime.handle("update", [mine()])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(root, in: CGSize(width: 332, height: 30))
        for id in ["mine.views", "mine.more", "mine.delete"] {
            let target = try XCTUnwrap(element(id, in: root))
            XCTAssertNotNil(target.style.onTap, id)
            XCTAssertEqual(target.style.pressScale, 1.03, id)
            XCTAssertEqual(target.style.pressOpacity, 1, id)
        }
        XCTAssertNotNil(try XCTUnwrap(element("mine.views", in: root)).style.onMenu)
        XCTAssertNotNil(try XCTUnwrap(element("mine.more", in: root)).style.onMenu)
        XCTAssertNil(try XCTUnwrap(element("mine.delete", in: root)).style.onMenu)
    }

    private func channel(
        sharable: Bool = true, seenCount: Int = 1200, likeCount: Int = 0, shareCount: Int = 0,
        hasReaction: Bool = false, decimalSeparator: String = "."
    ) -> Value {
        return .record([
            "kind": .string("channel"),
            "reactionIcons": reactionIcons,
            "notice": .record(["w": .double(0), "h": .double(0)]),
            "channel": .record([
                "hasStory": .bool(true),
                "seenCount": .int(seenCount),
                "decimalSeparator": .string(decimalSeparator),
                "sharable": .bool(sharable),
                "reactedCount": .int(likeCount),
                "forwardCount": .int(shareCount),
                "hasReaction": .bool(hasReaction),
                "viewsIcon": icon("viewers", 16, 11),
                "share": icon("share", 30, 30),
                "repost": icon("repost", 30, 30),
            ]),
        ])
    }

    private func layoutChannel(_ value: Value) throws -> (Element, LoomRuntime) {
        let runtime = try runtime()
        _ = runtime.handle("update", [value])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        LayoutEngine(measurer: FixedMeasurer()).layout(root, in: CGSize(width: 332, height: 30))
        return (root, runtime)
    }

    func testChannelBarFlushLikeWithShareAndRepost() throws {
        let (root, _) = try layoutChannel(channel())
        let like = frameInRoot(try XCTUnwrap(element("channel.like", in: root)))
        let repostButton = try XCTUnwrap(element("channel.repost", in: root))
        let shareButton = try XCTUnwrap(element("channel.share", in: root))
        let repost = frameInRoot(repostButton)
        let share = frameInRoot(shareButton)
        XCTAssertEqual(like.size, CGSize(width: 50, height: 30))
        XCTAssertEqual(like.maxX, 332)
        XCTAssertEqual(like.midY, 15)
        let layer = frameInRoot(try XCTUnwrap(element("channel.likeLayer", in: root)))
        XCTAssertEqual(layer.size, CGSize(width: 50, height: 50))
        XCTAssertEqual(layer.midY, 15)
        XCTAssertEqual(repost.size, CGSize(width: 24, height: 24))
        XCTAssertEqual(repost.maxX, like.minX)
        XCTAssertEqual(repost.midY, 15)
        XCTAssertEqual(share.size, CGSize(width: 24, height: 24))
        XCTAssertEqual(share.maxX, repost.minX - 10)
        for button in [shareButton, repostButton] {
            let icon = try XCTUnwrap(button.children.first { $0.kind == .image })
            let image = frameInRoot(icon)
            let hitTarget = frameInRoot(button)
            XCTAssertEqual(image.size, CGSize(width: 30, height: 30))
            XCTAssertEqual(image.midX, hitTarget.midX)
            XCTAssertEqual(image.midY, hitTarget.midY)
        }
        XCTAssertNil(element("channel.likeCount", in: root))
        XCTAssertNil(element("channel.shareCount", in: root))
    }

    func testChannelBarCountsOverlapTheLikeByFive() throws {
        let (root, _) = try layoutChannel(channel(likeCount: 12, shareCount: 3))
        let likeCount = frameInRoot(try XCTUnwrap(element("channel.likeCount", in: root)))
        let like = frameInRoot(try XCTUnwrap(element("channel.like", in: root)))
        let shareCount = frameInRoot(try XCTUnwrap(element("channel.shareCount", in: root)))
        let repost = frameInRoot(try XCTUnwrap(element("channel.repost", in: root)))
        let share = frameInRoot(try XCTUnwrap(element("channel.share", in: root)))
        XCTAssertEqual(likeCount.maxX, 332 - 16)
        XCTAssertEqual(like.maxX, likeCount.minX + 5)
        XCTAssertEqual(shareCount.maxX, like.minX + 5)
        XCTAssertEqual(repost.maxX, shareCount.minX - 5)
        XCTAssertEqual(share.maxX, repost.minX - 10)
    }

    func testChannelBarTruncatesCompactCountsUsingTheSystemDecimalSeparator() throws {
        let (root, _) = try layoutChannel(channel(seenCount: 2_147_483_647, likeCount: 1299, shareCount: 999_999, decimalSeparator: ","))
        XCTAssertEqual(element("channel.views", in: root)?.style.text, "2,1B")
        XCTAssertEqual(element("channel.likeCount", in: root)?.style.text, "1,2K")
        XCTAssertEqual(element("channel.shareCount", in: root)?.style.text, "999,9K")
    }

    func testChannelBarWithoutShareKeepsOnlyViewsAndLike() throws {
        let (root, _) = try layoutChannel(channel(sharable: false, shareCount: 3))
        XCTAssertNil(element("channel.share", in: root))
        XCTAssertNil(element("channel.repost", in: root))
        XCTAssertNil(element("channel.shareCount", in: root))
        let views = frameInRoot(try XCTUnwrap(element("channel.views", in: root)))
        XCTAssertGreaterThanOrEqual(views.minX, 16)
    }

    func testChannelLikeHidesItsGlyphWhileAReactionIsShown() throws {
        let (plain, _) = try layoutChannel(channel())
        let (reacted, _) = try layoutChannel(channel(hasReaction: true))
        func glyphs(_ root: Element) -> Int {
            var count = 0
            func walk(_ e: Element) {
                if e.kind == .image, e.style.image == "storyInput:icon:like" { count += 1 }
                e.children.forEach(walk)
            }
            walk(root)
            return count
        }
        XCTAssertEqual(glyphs(plain), 1)
        XCTAssertEqual(glyphs(reacted), 0)
        XCTAssertNotNil(element("channel.likeLayer", in: reacted))
        XCTAssertEqual(try XCTUnwrap(element("channel.like", in: plain)).style.pressOpacity, 1)
        XCTAssertNotNil(try XCTUnwrap(element("channel.like", in: plain)).style.onMenu)
    }

    private func icon(_ name: String, _ w: Double, _ h: Double) -> Value {
        .record(["name": .string("storyInput:icon:" + name), "w": .double(w), "h": .double(h)])
    }

    private var reactionIcons: Value {
        .record(["like": icon("like", 22, 20), "likePressed": icon("likePressed", 22, 20)])
    }

    private func action(x: Double, y: Double, w: Double, h: Double, key: String = "empty.voice", paid: Bool = false, glass: Bool = false) -> Value {
        .record([
            "x": .double(x), "y": .double(y), "w": .double(w), "h": .double(h),
            "key": .string(key), "glass": .bool(glass), "tint": .string("#0088ffff"),
            "label": .string("Action"), "tooltip": .string(""),
            "icon": icon("voice", 18, 24), "press": icon("voicePressed", 18, 24),
            "dyn": .record(["name": .string(""), "w": .double(0), "h": .double(0)]),
            "paid": .record(["on": .bool(paid), "w": .double(70), "price": .string("5"), "bg": .string("#2481ccff"), "fg": .string("#ffffffff"), "star": icon("star", 12, 12)]),
        ])
    }

    private func reply(width: Double = 326, height: Double = 50, hasReaction: Bool = false, paid: Bool = false) -> Value {
        let host = 480.0
        let top = host - height
        return .record([
            "kind": .string("reply"),
            "reactionIcons": reactionIcons,
            "notice": .record(["w": .double(0), "h": .double(0)]),
            "reply": .record([
                "w": .double(width), "h": .double(host), "barH": .double(height), "top": .double(top), "bg": .string("#00000099"),
                "attach": .record(["x": .double(0), "y": .double(top + height - 50), "icon": icon("attach", 24, 24), "press": icon("attachPressed", 24, 24)]),
                "field": .record(["x": .double(50), "y": .double(top), "w": .double(width - 150), "h": .double(height)]),
                "like": .record(["x": .double(width - 96), "y": .double(top + height - 50), "hasReaction": .bool(hasReaction), "wideInput": .bool(false), "emojiState": .int(0)]),
                "action": action(x: width - 46, y: top + height - 50, w: 46, h: 50, paid: paid),
            ]),
        ])
    }

    func testReplyBarKeepsItsSlotsOnTheBeta50PointGrid() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [reply(height: 80)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        LayoutEngine(measurer: FixedMeasurer()).layout(root, in: CGSize(width: 326, height: 480))
        let attach = frameInRoot(try XCTUnwrap(element("reply.attach", in: root)))
        let like = frameInRoot(try XCTUnwrap(element("reply.like", in: root)))
        let action = frameInRoot(try XCTUnwrap(element("reply.action", in: root)))
        let field = frameInRoot(try XCTUnwrap(element("reply.field", in: root)))
        XCTAssertEqual(attach, CGRect(x: 0, y: 430, width: 50, height: 50))
        XCTAssertEqual(action, CGRect(x: 280, y: 430, width: 46, height: 50))
        XCTAssertEqual(like, CGRect(x: 230, y: 430, width: 50, height: 50))
        XCTAssertEqual(field.minX, 50)
        XCTAssertEqual(field.width, 176)
        XCTAssertEqual(field.maxY, 480)
        XCTAssertEqual(try XCTUnwrap(element("reply.field", in: root)).kind, .media)
        XCTAssertEqual(try XCTUnwrap(element("reply.likeLayer", in: root)).kind, .media)
    }

    func testReplyGrowthKeepsTheBottomEdgeAndStableControlsInPlace() throws {
        func frames(height: Double) throws -> (bg: CGRect, attach: CGRect, action: CGRect, like: CGRect, field: CGRect) {
            let runtime = try self.runtime()
            _ = runtime.handle("update", [reply(height: height)])
            _ = runtime.flush()
            let root = try XCTUnwrap(runtime.root)
            LayoutEngine(measurer: FixedMeasurer()).layout(root, in: CGSize(width: 326, height: 480))
            return (
                frameInRoot(try XCTUnwrap(element("reply.bg", in: root))),
                frameInRoot(try XCTUnwrap(element("reply.attach", in: root))),
                frameInRoot(try XCTUnwrap(element("reply.action", in: root))),
                frameInRoot(try XCTUnwrap(element("reply.like", in: root))),
                frameInRoot(try XCTUnwrap(element("reply.field", in: root)))
            )
        }
        let single = try frames(height: 50)
        let threeLines = try frames(height: 50 + 2 * 18 + 16)
        XCTAssertEqual(single.bg.maxY, 480)
        XCTAssertEqual(threeLines.bg.maxY, 480)
        XCTAssertEqual(threeLines.bg.height, 102)
        XCTAssertEqual(threeLines.attach, single.attach)
        XCTAssertEqual(threeLines.action, single.action)
        XCTAssertEqual(threeLines.like, single.like)
        XCTAssertEqual(single.field.maxY, 480)
        XCTAssertEqual(threeLines.field.maxY, 480)
        XCTAssertEqual(threeLines.field.minY, single.field.minY - 52)
    }

    func testReplyControlsPressWithoutDimmingAndOpenTheirMenus() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [reply()])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let attach = try XCTUnwrap(element("reply.attach", in: root))
        let like = try XCTUnwrap(element("reply.like", in: root))
        let action = try XCTUnwrap(element("reply.action", in: root))
        XCTAssertEqual(attach.style.pressOpacity, 1)
        XCTAssertNotNil(attach.style.onTap)
        XCTAssertNotNil(attach.style.onMenu)
        XCTAssertEqual(like.style.pressOpacity, 1)
        XCTAssertNotNil(like.style.onMenu)
        XCTAssertEqual(action.style.pressScale, 1.03)
        XCTAssertEqual(action.style.pressOpacity, 1)
        XCTAssertNotNil(action.style.onTap)
        XCTAssertNotNil(action.style.onMenu)
        XCTAssertNotNil(action.style.onLongPress)
    }

    func testReplyLikeGlyphDisappearsWhileAReactionIsShown() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [reply(hasReaction: true)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        let like = try XCTUnwrap(element("reply.like", in: root))
        XCTAssertFalse(like.children.contains { $0.kind == .image })
        XCTAssertNotNil(element("reply.likeLayer", in: root))
    }

    func testReplyPaidActionDrawsTheStarsCapsule() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [reply(paid: true)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        func texts(_ e: Element) -> [String] {
            (e.kind == .text ? [e.style.text] : []) + e.children.flatMap(texts)
        }
        XCTAssertEqual(texts(try XCTUnwrap(element("reply.action", in: root))), ["5"])
    }

    private func live(sendAs: Bool = false, toggle: Bool = true, extra: Bool = true) -> Value {
        .record([
            "kind": .string("live"),
            "notice": .record(["w": .double(0), "h": .double(0)]),
            "live": .record([
                "w": .double(326), "h": .double(40), "bg": .string("#3d444bcc"),
                "toggle": .record(["on": .bool(toggle), "x": .double(0), "y": .double(0), "bg": .string("#3d444bcc"), "label": .string("Hide"), "value": .string(""), "icon": icon("toggleConceal", 24, 24)]),
                "container": .record(["x": .double(toggle ? 50 : 0), "y": .double(0), "w": .double(200), "h": .double(40)]),
                "sendAs": .record(["on": .bool(sendAs), "x": .double(50), "y": .double(0), "w": .double(40), "h": .double(40)]),
                "field": .record(["x": .double(60), "y": .double(0), "w": .double(150), "h": .double(40)]),
                "like": extra ? .record(["on": .bool(true), "x": .double(204), "y": .double(0), "w": .double(46), "h": .double(40), "key": .string("setPrice"), "glass": .bool(false), "tint": .string(""), "label": .string("Set price"), "tooltip": .string(""), "icon": icon("setPrice", 18, 18), "press": icon("setPricePressed", 18, 18), "dyn": .record(["name": .string(""), "w": .double(0), "h": .double(0)]), "paid": .record(["on": .bool(false), "w": .double(0), "price": .string(""), "bg": .string(""), "fg": .string(""), "star": icon("star", 0, 0)])]) : .record(["on": .bool(false)]),
                "action": action(x: 280, y: 0, w: 46, h: 40),
            ]),
        ])
    }

    func testLiveBarDrawsToggleContainerFieldAndActions() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [live()])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        LayoutEngine(measurer: FixedMeasurer()).layout(root, in: CGSize(width: 326, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("live.toggle", in: root))), CGRect(x: 0, y: 0, width: 40, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("live.container", in: root))), CGRect(x: 50, y: 0, width: 200, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("live.action", in: root))), CGRect(x: 280, y: 0, width: 46, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("live.like", in: root))), CGRect(x: 204, y: 0, width: 46, height: 40))
        XCTAssertNil(element("live.sendAs", in: root))
        XCTAssertNotNil(try XCTUnwrap(element("live.toggle", in: root)).style.onTap)
    }

    func testLiveBarOmitsHiddenPartsAndHostsSendAsWhenPresent() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [live(sendAs: true, toggle: false, extra: false)])
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        XCTAssertNil(element("live.toggle", in: root))
        XCTAssertNil(element("live.like", in: root))
        XCTAssertEqual(try XCTUnwrap(element("live.sendAs", in: root)).kind, .media)
    }

    func testBotAndEmptyKindsDrawNothing() throws {
        let runtime = try runtime()
        update(runtime, kind: "bot")
        let root = try XCTUnwrap(runtime.root)
        XCTAssertNil(element("unavailable", in: root))
        XCTAssertNil(element("notice", in: root))
    }
}
