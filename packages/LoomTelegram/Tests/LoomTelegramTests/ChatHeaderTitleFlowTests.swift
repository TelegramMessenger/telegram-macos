import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderTitleFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The avatar (AvatarStoryControl, hosted) sits 4 pt from the pill's leading edge, vertically centred",
        "The title starts at the text origin the host computes (avatar + companions + 8 + left status + lock) and truncates before the right status control and the 14 pt right padding",
        "The verified / emoji status control follows the title 2 pt after its trailing edge, 1 pt below its top",
        "The status line sits 1 pt below the title at the base text x; the working dots are drawn, the remaining ones keep their width in clear",
        "Typing activities replace the status line at the same x, 1 pt above it",
        "Agent and companion avatars follow the avatar every 17 pt at its size and y, each but the last cut where the next one overlaps (CompanionMask)",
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

    private func record(_ extra: [String: Value] = [:]) -> Value {
        var r: [String: Value] = [
            "title": .string("Anna"), "titleColor": .string("text"), "titleX": .double(44), "titleY": .double(4),
            "status": .list([.record(["text": .string("online"), "color": .string("accent")])]), "statusShown": .bool(true), "statusY": .double(21), "shimmer": .bool(false), "baseX": .double(44),
            "avatarW": .double(32), "avatarH": .double(32), "avatarY": .double(4), "topic": .bool(false), "companions": .list([]),
            "leftW": .double(0), "leftH": .double(0), "leftY": .double(0), "lock": .string(""), "lockX": .double(0), "lockY": .double(0), "lockW": .double(0), "lockH": .double(0),
            "rightW": .double(0), "rightH": .double(0), "rightInset": .double(0), "activitiesW": .double(0), "activitiesH": .double(0), "activitiesY": .double(0),
        ]
        for (k, v) in extra { r[k] = v }
        return .record(r)
    }

    private func run(_ panel: Value, width: CGFloat) throws -> Element {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.title.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: 40))
        return runtime.root
    }

    func testTitleStatusAndAvatarPositions() throws {
        let root = try run(record(), width: 300)
        let avatar = try XCTUnwrap(element("avatar", in: root))
        XCTAssertEqual(origin(avatar), CGPoint(x: 4, y: 4), legacyBehaviors[0])
        XCTAssertEqual(avatar.frame.size, CGSize(width: 32, height: 32), legacyBehaviors[0])
        let title = try XCTUnwrap(element("title", in: root))
        XCTAssertEqual(origin(title), CGPoint(x: 44, y: 4), legacyBehaviors[1])
        XCTAssertLessThanOrEqual(title.frame.width, 300 - 44 - 14, legacyBehaviors[1])
        let status = try XCTUnwrap(element("status", in: root))
        XCTAssertEqual(origin(status), CGPoint(x: 44, y: 21), legacyBehaviors[3])
        for id in ["topic", "left", "right", "activities"] {
            XCTAssertNil(element(id, in: root), id)
        }
    }

    func testRightStatusFollowsTitle() throws {
        let root = try run(record(["rightW": .double(16), "rightH": .double(16), "rightInset": .double(20)]), width: 300)
        let title = try XCTUnwrap(element("title", in: root))
        let right = try XCTUnwrap(element("right", in: root))
        let t = origin(title)
        XCTAssertEqual(origin(right).x, t.x + title.frame.width + 2, legacyBehaviors[2])
        XCTAssertEqual(origin(right).y, t.y + 1, legacyBehaviors[2])
        XCTAssertLessThanOrEqual(title.frame.width, 300 - 44 - 14 - 20, legacyBehaviors[1])
    }

    func testDotsAndActivities() throws {
        let spans: Value = .list([.record(["text": .string("thinking"), "color": .string("secondary")]), .record(["text": .string("."), "color": .string("secondary")]), .record(["text": .string(".."), "color": .string("clear")])])
        let root = try run(record(["status": spans, "shimmer": .bool(true)]), width: 300)
        let status = try XCTUnwrap(element("status", in: root))
        XCTAssertEqual(status.style.mask, .string("shimmer"), legacyBehaviors[3])
        let typing = try run(record(["statusShown": .bool(false), "activitiesW": .double(80), "activitiesH": .double(16), "activitiesY": .double(19)]), width: 300)
        XCTAssertNil(element("status", in: typing), legacyBehaviors[4])
        let activities = try XCTUnwrap(element("activities", in: typing))
        XCTAssertEqual(origin(activities), CGPoint(x: 44, y: 19), legacyBehaviors[4])
    }

    func testCompanionsFollowTheAvatar() throws {
        let companions: Value = .list([
            .record(["key": .string("1"), "id": .string("companion:1"), "name": .string("chatHeaderTitleCut:1"), "x": .double(21)]),
            .record(["key": .string("2"), "id": .string("companion:2"), "name": .string("peerAvatar:2"), "x": .double(38)]),
        ])
        let root = try run(record(["companions": companions, "titleX": .double(78), "baseX": .double(78)]), width: 300)
        let first = try XCTUnwrap(element("companion:1", in: root))
        let second = try XCTUnwrap(element("companion:2", in: root))
        XCTAssertEqual(origin(first), CGPoint(x: 21, y: 4), legacyBehaviors[5])
        XCTAssertEqual(origin(second), CGPoint(x: 38, y: 4), legacyBehaviors[5])
        XCTAssertEqual(first.frame.size, CGSize(width: 32, height: 32), legacyBehaviors[5])
        XCTAssertEqual(first.style.image, "chatHeaderTitleCut:1", legacyBehaviors[5])
        let title = try XCTUnwrap(element("title", in: root))
        XCTAssertEqual(origin(title).x, 78, legacyBehaviors[1])
    }
}
