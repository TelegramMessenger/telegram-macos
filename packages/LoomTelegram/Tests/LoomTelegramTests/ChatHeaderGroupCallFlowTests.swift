import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderGroupCallFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The title (medium 13) ends at the panel's middle line and the member count (12, grey, rolling digits) starts there, both at x 22",
        "The top participants' avatars are the legacy AvatarContentViews (speaking rings, fake audio levels at 30 fps), hosted 24 pt apart and keyed by peer; they spring in and out and move when the list changes",
        "Avatars hide when the panel is narrower than 300 pt (the host hides the hosted views; the document keeps them, so a resize does not run their exit)",
        "Join sits 10 pt from the trailing edge; a click on it, on the scheduled timer or anywhere on the panel joins the call",
        "A scheduled call without participants shows the gradient timer button instead of Join",
        "Join fades out while the account is already in this call",
        "Loom avatars: each is the legacy AvatarContentView geometry, a 38 pt box with the 30 pt photo at (4, 4) (rendered at 38 pt, the second and third cut by the previous one with inset 6, cross-faded on index change), the first avatar on top",
        "Loom avatars: a speaker gets the legacy VoiceBlobView (46 pt, centred, accent, max level 0.3, blob ranges 0/0, 0.7/0.8, 0.8/0.9) once its level was above 0, and the photo scales to 1.03 + level x 0.07 over 0.1 s",
        "Loom avatars: pressing the panel dims them to 0.6, and below 300 pt they are hidden without an exit",
        "The scheduled timer sits 10 pt from the edge after layout and 23 pt on its next tick, animating placement only after an animated update",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
        var push: ((Value) -> Void)?
    }

    private func loomAvatar(_ key: String, index: Int, level: Double = 0, blob: Bool = false, scale: Double = 1) -> Value {
        .record(LoomRecord([
            "key": .string(key), "name": .string("groupcall:\(key)"), "loom": .bool(true),
            "image": .string("peerContent:38:6:0:\(key)"), "clip": .string("peerContent:38:6:1:\(key)"), "clipped": .bool(index != 0),
            "x": .double(Double(150 + index * 24)), "level": .double(level), "speaking": .bool(level > 0), "blob": .bool(blob), "scale": .double(scale),
        ]))
    }

    private func loomRecord(_ avatars: [Value], shown: Bool = true, dim: Bool = false) -> Value {
        guard case let .record(base) = record(avatars: []) else { return .null }
        var fields: [String: Value] = [:]
        for key in base.keys { fields[key] = base[key] }
        fields["avatars"] = .list(avatars)
        fields["avatarsShown"] = .bool(shown)
        fields["dim"] = .bool(dim)
        return .record(LoomRecord(fields))
    }

    private func loomAvatarRoots(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { e in
            guard e.kind == .image, e.style.image.hasPrefix("peerContent:38:6:0:") else { return }
            var node = e.parent
            var roots: [Element] = []
            while let current = node, roots.count < 3 {
                if !current.kind.isTransparent { roots.append(current) }
                node = current.parent
            }
            if roots.count == 3 { found.append(roots[2]) }
        }
        return found
    }

    func testLoomAvatarsUseTheAvatarContentGeometry() throws {
        let calls = Calls()
        let runtime = try make(calls)
        calls.push?(loomRecord([loomAvatar("3", index: 2), loomAvatar("2", index: 1), loomAvatar("1", index: 0)]))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        XCTAssertTrue(avatars(runtime).isEmpty, legacyBehaviors[6])
        let roots = loomAvatarRoots(runtime)
        XCTAssertEqual(roots.map { $0.frame.minX }, [198, 174, 150], legacyBehaviors[6])
        XCTAssertTrue(roots.allSatisfy { $0.frame.size == CGSize(width: 38, height: 38) && $0.style.transition == "springGrow|springShrink" }, legacyBehaviors[6])
        var photos: [Element] = []
        var clips: [Element] = []
        runtime.root.forEachDescendant { e in
            guard e.kind == .image else { return }
            if e.style.image.hasPrefix("peerContent:38:6:0:") { photos.append(e) }
            if e.style.image.hasPrefix("peerContent:38:6:1:") { clips.append(e) }
        }
        XCTAssertEqual(photos.map { $0.style.opacity }, [0, 0, 1], legacyBehaviors[6])
        XCTAssertEqual(clips.map { $0.style.opacity }, [1, 1, 0], legacyBehaviors[6])
        XCTAssertEqual(photos.first?.parent?.frame, CGRect(x: 4, y: 4, width: 30, height: 30), legacyBehaviors[6])
    }

    func testLoomSpeakerGetsTheVoiceBlobAndScale() throws {
        let calls = Calls()
        let runtime = try make(calls)
        calls.push?(loomRecord([loomAvatar("1", index: 0, level: 0.3, blob: true, scale: 1.1)]))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        var blob: Element?
        var photo: Element?
        runtime.root.forEachDescendant { e in
            if e.kind == .voiceBlob { blob = e }
            if e.kind == .image, e.style.image.hasPrefix("peerContent:38:6:0:") { photo = e }
        }
        let ring = try XCTUnwrap(blob)
        XCTAssertEqual(ring.frame.size, CGSize(width: 46, height: 46), legacyBehaviors[7])
        XCTAssertEqual(ring.style.offsetX, -4, legacyBehaviors[7])
        XCTAssertEqual(ring.style.offsetY, -4, legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(photo?.parent).style.scale, 1.1, legacyBehaviors[7])
        calls.push?(loomRecord([loomAvatar("1", index: 0)]))
        _ = runtime.flush()
        var removed = true
        runtime.root.forEachDescendant { if $0.kind == .voiceBlob { removed = false } }
        XCTAssertTrue(removed, legacyBehaviors[7])
    }

    func testLoomAvatarsDimOnPressAndHideWhenNarrow() throws {
        let calls = Calls()
        let runtime = try make(calls)
        calls.push?(loomRecord([loomAvatar("1", index: 0)], shown: false, dim: true))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        let root = try XCTUnwrap(loomAvatarRoots(runtime).first)
        let dimmed = try XCTUnwrap(root.children.first { !$0.kind.isTransparent })
        XCTAssertEqual(dimmed.style.opacity, 0.6, legacyBehaviors[8])
        var wrapper = root.parent
        while let current = wrapper, current.kind.isTransparent { wrapper = current.parent }
        XCTAssertEqual(try XCTUnwrap(wrapper).style.opacity, 0, legacyBehaviors[8])
        XCTAssertEqual(loomAvatarRoots(runtime).count, 1, legacyBehaviors[8])
    }

    private func record(avatars: [String], timer: String = "", joinActive: Bool = true, timerX: Double = 320, animateTimer: Bool = false, timerGlyphTransition: String = "", captionWidth: Double? = nil) -> Value {
        let members = captionWidth.map { width in
            [Value.record(["text": .string("Scheduled for Wednesday evening"), "digit": .bool(false), "w": .double(width)])]
        } ?? ["1", "2", " participants"].map { Value.record(["text": .string($0), "digit": .bool($0.count == 1), "w": .double(7)]) }
        return .record([
            "title": .string("Video Chat"), "titleY": .double(4), "members": .list(members), "membersLabel": .string(captionWidth == nil ? "12 participants" : "Scheduled for Wednesday evening"), "rollUp": .bool(true), "membersY": .double(20),
            "avatars": .list(avatars.enumerated().map { .record(["key": .string($0.element), "name": .string("groupcall:\($0.element)"), "loom": .bool(false), "x": .double(Double(150 + $0.offset * 24))]) }),
            "joinShown": .bool(timer.isEmpty), "joinActive": .bool(joinActive), "join": .string("Join"), "joinWidth": .double(44), "joinHeight": .double(24), "joinY": .double(8),
            "timer": .string(timer), "timerSegments": .list(timer.map { .record(["text": .string(String($0)), "digit": .bool($0.isNumber), "w": .double(7)]) }), "timerAxis": .list([.double(1), .double(0.1)]), "timerWidth": .double(50), "timerX": .double(timerX), "animateTimer": .bool(animateTimer), "timerGlyphTransition": .string(timerGlyphTransition), "timerTextY": .double(4),
        ])
    }

    private func make(_ calls: Calls, width: Double = 380) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.groupcall.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            calls.push = push
            push(self.record(avatars: ["1", "2", "3"]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(width))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 40))
        return runtime
    }

    private func avatars(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .media, $0.style.image.hasPrefix("groupcall:") { found.append($0) } }
        return found
    }

    func testLayoutAndJoin() throws {
        let calls = Calls()
        let runtime = try make(calls)
        let hosted = avatars(runtime)
        XCTAssertEqual(hosted.map { $0.frame.minX }, [150, 174, 198], legacyBehaviors[1])
        XCTAssertEqual(hosted.first?.frame.size, CGSize(width: 38, height: 38), legacyBehaviors[1])
        XCTAssertTrue(hosted.allSatisfy { $0.style.transition == "springGrow|springShrink" }, legacyBehaviors[1])
        let join = try XCTUnwrap(element("join", in: runtime.root))
        XCTAssertEqual(join.frame.maxX, 370, legacyBehaviors[3])
        for id in ["join", "open"] {
            let e = try XCTUnwrap(element(id, in: runtime.root))
            runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
            _ = runtime.flush()
        }
        XCTAssertEqual(calls.taps, ["joinGroupCall", "joinGroupCall"], legacyBehaviors[3])
    }

    func testNarrowPanelKeepsTheHostedAvatarsForTheHostToHide() throws {
        let runtime = try make(Calls(), width: 290)
        XCTAssertEqual(avatars(runtime).count, 3, legacyBehaviors[2])
    }

    func testScheduledShowsTheTimerInsteadOfJoin() throws {
        let calls = Calls()
        let runtime = try make(calls)
        calls.push?(record(avatars: [], timer: "05:00"))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        XCTAssertNil(element("join", in: runtime.root), legacyBehaviors[4])
        let timer = try XCTUnwrap(element("timer", in: runtime.root))
        XCTAssertEqual(timer.frame.maxX, 370, legacyBehaviors[4])
        runtime.perform(action: try XCTUnwrap(timer.style.onTap), on: timer)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["joinGroupCall"], legacyBehaviors[3])
    }

    func testScheduledTimerLayoutTickAndResize() throws {
        let calls = Calls()
        let runtime = try make(calls)
        func timerFrame(width: Double, x: Double, animated: Bool) throws -> Element {
            runtime.set("width", .double(width))
            calls.push?(record(avatars: [], timer: "05:00", timerX: x, animateTimer: animated))
            _ = runtime.flush()
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 40))
            return try XCTUnwrap(element("timer", in: runtime.root))
        }

        let initial = try timerFrame(width: 380, x: 320, animated: false)
        XCTAssertEqual(initial.frame, CGRect(x: 320, y: 8, width: 50, height: 24), legacyBehaviors[9])
        XCTAssertEqual(initial.style.animation, 0)

        let initialTick = try timerFrame(width: 380, x: 307, animated: false)
        XCTAssertEqual(initialTick.frame.maxX, 357, legacyBehaviors[9])
        XCTAssertEqual(initialTick.style.animation, 0)

        let tick = try timerFrame(width: 380, x: 307, animated: true)
        XCTAssertEqual(tick.frame.maxX, 357, legacyBehaviors[9])
        XCTAssertEqual(tick.style.animation, 0.2)
        XCTAssertEqual(tick.style.animationCurve?.kind, .timing("easeOut"))

        let resized = try timerFrame(width: 300, x: 240, animated: false)
        XCTAssertEqual(resized.frame.maxX, 290, legacyBehaviors[9])
        XCTAssertEqual(resized.style.animation, 0)
    }

    func testScheduledTimerGlyphTransitionIsIndependentOfPlacement() throws {
        let calls = Calls()
        let runtime = try make(calls)
        func transitions(timer: String, animation: String) throws -> [String] {
            calls.push?(record(avatars: [], timer: timer, timerGlyphTransition: animation))
            _ = runtime.flush()
            let timer = try XCTUnwrap(element("timer", in: runtime.root))
            XCTAssertEqual(timer.style.animation, 0)
            var glyphs: [Element] = []
            timer.forEachDescendant { if $0.kind == .text { glyphs.append($0) } }
            return glyphs.map { $0.style.contentTransition }
        }

        XCTAssertEqual(try transitions(timer: "05:06", animation: ""), ["", "", "", "", ""])
        XCTAssertEqual(try transitions(timer: "05:05", animation: "pushUp"), ["pushUp", "pushUp", "fade", "pushUp", "pushUp"])
        XCTAssertEqual(try transitions(timer: "06:05", animation: "push"), ["push", "push", "fade", "push", "push"])
        XCTAssertEqual(try transitions(timer: "06:05", animation: ""), ["", "", "", "", ""])
    }

    func testScheduledCaptionKeepsItsMeasuredWidthUntilTheModelRefresh() throws {
        let calls = Calls()
        let runtime = try make(calls)
        func caption(width: Double, measuredWidth: Double) throws -> Element {
            runtime.set("width", .double(width))
            calls.push?(record(avatars: [], timer: "05:06", captionWidth: measuredWidth))
            _ = runtime.flush()
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 40))
            var caption: Element?
            runtime.root.forEachDescendant { if $0.style.accessibilityLabel == "Scheduled for Wednesday evening" { caption = $0 } }
            return try XCTUnwrap(caption)
        }

        let initial = try caption(width: 380, measuredWidth: 188).frame
        XCTAssertEqual(initial.origin, CGPoint(x: 22, y: 20))
        XCTAssertEqual(initial.width, 188)
        XCTAssertEqual(try caption(width: 300, measuredWidth: 188).frame, initial)
        XCTAssertEqual(try caption(width: 300, measuredWidth: 145).frame.width, 145)
    }

    func testJoinFadesInsideTheCall() throws {
        let calls = Calls()
        let runtime = try make(calls)
        calls.push?(record(avatars: ["1"], joinActive: false))
        _ = runtime.flush()
        XCTAssertEqual(try XCTUnwrap(element("join", in: runtime.root)).style.opacity, 0, legacyBehaviors[5])
    }
}
