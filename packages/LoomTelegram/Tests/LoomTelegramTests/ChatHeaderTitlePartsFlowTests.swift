import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderTitlePartsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatActivitiesView sits at the base text x, 1 pt above the status line; its indicator is 26 x 20 at (0, -4) and the text follows the indicator",
        "AvatarStoryControl insets the avatar by 3 pt inside the 32 pt story ring",
        "The live stream badge is centred under the avatar, its bottom on the avatar's bottom edge",
        "A static verified / premium / scam / fake mark sits in the status control box after the title, vertically centred (focus) at x 0",
        "A static topic icon replaces the avatar at (5, 5), 30 x 30",
        "Ineligible avatars stay the hosted AvatarStoryControl slot",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func origin(_ element: Element) -> CGPoint {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var current: Element? = element
        while let e = current {
            x += e.frame.minX + e.style.offsetX
            y += e.frame.minY + e.style.offsetY
            current = e.parent
        }
        return CGPoint(x: x, y: y)
    }

    private func numbers(_ values: [Double]) -> Value {
        .list(values.map { .double($0) })
    }

    private func record(_ extra: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "title": .string("Anna"), "titleColor": .string("text"), "titleX": .double(44), "titleY": .double(4),
            "status": .list([]), "statusShown": .bool(false), "statusY": .double(21), "shimmer": .bool(false), "baseX": .double(44),
            "avatarW": .double(32), "avatarH": .double(32), "avatarY": .double(4), "topic": .bool(false), "companions": .list([]),
            "leftW": .double(0), "leftH": .double(0), "leftY": .double(0), "lock": .string(""), "lockX": .double(0), "lockY": .double(0), "lockW": .double(0), "lockH": .double(0),
            "rightW": .double(16), "rightH": .double(16), "rightInset": .double(20), "activitiesW": .double(0), "activitiesH": .double(0), "activitiesY": .double(19),
            "act": .record(["on": .bool(false), "kind": .string("")]), "av": .record(["mode": .string("hosted"), "live": .string(""), "liveOn": .bool(false)]),
            "mark": .record(["on": .bool(false), "image": .string("")]), "topicIcon": .record(["on": .bool(false), "image": .string("")]),
        ]
        for (k, v) in extra { r[k] = v }
        return .record(LoomRecord(r))
    }

    private func typing() -> Value {
        .record([
            "on": .bool(true), "kind": .string("typing"), "text": .string("typing"), "color": .string("#3390ECFF"), "shape": .string("#3390ECFF"),
            "iw": .double(26), "ih": .double(20), "iy": .double(-4), "w": .double(70), "h": .double(16), "d": .double(0.7),
            "dots": .list((0 ..< 3).map { index in
                .record([
                    "k": .string(String(index)), "x": .double(2.5 + 6 * Double(index)), "y": .double(10.5),
                    "s": numbers([0.7, 1, 0.7]), "o": numbers([0.75, 1.1, 0.75]),
                ])
            }),
        ])
    }

    private func stroke(_ key: String) -> Value {
        .record([
            "k": .string(key), "colors": .list([.string("#34C76FFF"), .string("#3DA1FDFF")]),
            "path": .string("M31 16 C31 24.2843 24.2843 31 16 31 C7.7157 31 1 24.2843 1 16 C1 7.7157 7.7157 1 16 1 C24.2843 1 31 7.7157 31 16"),
            "lw": .double(2), "x": .double(1), "y": .double(1), "w": .double(30), "h": .double(30),
        ])
    }

    private func ring(loading: Bool) -> Value {
        .record([
            "on": .bool(true), "size": .double(32), "loading": .bool(loading), "passes": .list([stroke("full")]),
            "dash": stroke("dash"), "dashEnd": .double(0.0333), "count": .double(30), "step": .double(11.988),
        ])
    }

    private func run(_ panel: Value, width: CGFloat = 300) throws -> Element {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.title.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: 40))
        return runtime.root
    }

    func testTypingActivityIsDrawnAtTheStatusLine() throws {
        let root = try run(record(["act": typing()]))
        let activity = try XCTUnwrap(element("activities", in: root))
        XCTAssertEqual(origin(activity), CGPoint(x: 44, y: 19), legacyBehaviors[0])
        XCTAssertNotEqual(activity.kind, .media, legacyBehaviors[0])
        let indicator = try XCTUnwrap(element("activity.indicator.typing", in: root))
        XCTAssertEqual(origin(indicator), CGPoint(x: 44, y: 15), legacyBehaviors[0])
        XCTAssertEqual(indicator.frame.size, CGSize(width: 26, height: 20), legacyBehaviors[0])
        let text = try XCTUnwrap(element("activity.text", in: root))
        XCTAssertEqual(origin(text).x, 70, legacyBehaviors[0])
        let dot = try XCTUnwrap(element("activity.dot.1", in: root))
        XCTAssertEqual(origin(dot), CGPoint(x: 44 + 8.5, y: 15 + 10.5), legacyBehaviors[0])
        XCTAssertNotNil(dot.style.keyframes, legacyBehaviors[0])
    }

    func testDrawnAvatarWithRingAndLiveBadge() throws {
        let av: Value = .record([
            "mode": .string("drawn"), "image": .string("chatHeaderPart:avatar:1"), "size": .double(32), "side": .double(26), "inset": .double(3),
            "ring": ring(loading: false), "holeOn": .bool(false), "holePath": .string("M0 0 H32 V32 H0 Z"), "holeW": .double(32), "holeH": .double(32), "holeY": .double(0),
            "liveOn": .bool(true), "live": .string("chatHeaderPart:live:a"), "liveW": .double(24), "liveH": .double(12), "liveX": .double(4), "liveY": .double(20),
        ])
        let root = try run(record(["av": av]))
        let avatar = try XCTUnwrap(element("avatar", in: root))
        XCTAssertEqual(origin(avatar), CGPoint(x: 4, y: 4), legacyBehaviors[1])
        XCTAssertNotEqual(avatar.kind, .media, legacyBehaviors[1])
        let image = try XCTUnwrap(element("avatar.image", in: root))
        XCTAssertEqual(origin(image), CGPoint(x: 7, y: 7), legacyBehaviors[1])
        XCTAssertEqual(image.frame.size, CGSize(width: 26, height: 26), legacyBehaviors[1])
        let ring = try XCTUnwrap(element("avatar.ring", in: root))
        XCTAssertEqual(ring.frame.size, CGSize(width: 32, height: 32), legacyBehaviors[1])
        let live = try XCTUnwrap(element("avatar.live", in: root))
        XCTAssertEqual(origin(live), CGPoint(x: 8, y: 24), legacyBehaviors[2])
    }

    func testStoryRingIsDrawnWithGradientStrokesAndLoadingDashes() throws {
        let base: [String: Value] = [
            "mode": .string("drawn"), "image": .string("chatHeaderPart:avatar:1"), "size": .double(32), "side": .double(26), "inset": .double(3),
            "holeOn": .bool(false), "holePath": .string("M0 0 H32 V32 H0 Z"), "holeW": .double(32), "holeH": .double(32), "holeY": .double(0), "live": .string(""), "liveOn": .bool(false),
        ]
        var idle = base
        idle["ring"] = ring(loading: false)
        var root = try run(record(["av": .record(LoomRecord(idle))]))
        let full = try XCTUnwrap(element("avatar.ring.full", in: root), "AvatarStoryIndicatorComponent strokes the ring with a vertical gradient")
        XCTAssertEqual(full.frame.size, CGSize(width: 32, height: 32))
        XCTAssertNotEqual(full.kind, .media)
        XCTAssertNil(element("avatar.ring.loading", in: root))

        var loading = base
        loading["ring"] = ring(loading: true)
        root = try run(record(["av": .record(LoomRecord(loading))]))
        let dashes = try XCTUnwrap(element("avatar.ring.loading", in: root), "pushLoadingStatus shows the rotating dash replicator")
        XCTAssertEqual(dashes.frame.size, CGSize(width: 32, height: 32))
        XCTAssertEqual(try XCTUnwrap(element("avatar.ring.passes", in: root)).style.opacity, 0, "The static ring fades out while loading")
    }

    func testHostedAvatarFallback() throws {
        let root = try run(record(["activitiesW": .double(80), "activitiesH": .double(16)]))
        let avatar = try XCTUnwrap(element("avatar", in: root))
        XCTAssertEqual(avatar.kind, .media, legacyBehaviors[5])
        XCTAssertNil(element("avatar.live", in: root), legacyBehaviors[5])
        XCTAssertEqual(try XCTUnwrap(element("activities", in: root)).kind, .media, legacyBehaviors[5])
        XCTAssertEqual(try XCTUnwrap(element("right", in: root)).kind, .media, legacyBehaviors[5])
    }

    func testCompanionHoleMasksTheDrawnAvatar() throws {
        let av: Value = .record([
            "mode": .string("drawn"), "image": .string("chatHeaderPart:avatar:1"), "size": .double(32), "side": .double(32), "inset": .double(0),
            "ring": .record(["on": .bool(false)]), "holeOn": .bool(true), "holePath": .string("M0 2 H32 V34 H0 Z M51 18 C51 27.9 42.9 36 33 36 C23.1 36 15 27.9 15 18 C15 8.1 23.1 0 33 0 C42.9 0 51 8.1 51 18 Z"),
            "holeW": .double(51), "holeH": .double(36), "holeY": .double(-2), "live": .string(""), "liveOn": .bool(false),
        ])
        let root = try run(record(["av": av]))
        let image = try XCTUnwrap(element("avatar.image", in: root))
        XCTAssertEqual(origin(image), CGPoint(x: 4, y: 4), legacyBehaviors[1])
        var masked = false
        var current = image.parent
        while let e = current {
            if e.style.mask != .null || e.children.contains(where: { $0.style.mask != .null }) { masked = true }
            if e.style.id == "avatar" { break }
            current = e.parent
        }
        XCTAssertTrue(masked, "The avatar is cut where the first companion overlaps (CompanionMask)")
    }

    func testStaticStatusMarkAndTopicIcon() throws {
        let mark: Value = .record(["on": .bool(true), "image": .string("chatHeaderPart:status:a"), "x": .double(0), "y": .double(1), "w": .double(14), "h": .double(14)])
        let root = try run(record(["mark": mark, "topicIcon": .record(["on": .bool(true), "image": .string("chatHeaderPart:topic:x:k")]), "av": .record(["mode": .string("none"), "live": .string(""), "liveOn": .bool(false)])]))
        let status = try XCTUnwrap(element("status.image", in: root))
        let right = try XCTUnwrap(element("right", in: root))
        XCTAssertEqual(origin(status).y - origin(right).y, 1, legacyBehaviors[3])
        XCTAssertEqual(status.frame.size, CGSize(width: 14, height: 14), legacyBehaviors[3])
        let topic = try XCTUnwrap(element("topic", in: root))
        XCTAssertEqual(origin(topic), CGPoint(x: 5, y: 5), legacyBehaviors[4])
        XCTAssertNotEqual(topic.kind, .media, legacyBehaviors[4])
        XCTAssertNil(element("avatar", in: root), legacyBehaviors[4])
    }
}
