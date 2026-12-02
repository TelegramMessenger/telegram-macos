import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderStackFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatHeaderBubblesView's GlassContainerView (spacing 5) holds one 20 pt ghost per shown bubble and ChatHeaderController adds the panel and inline pinned ghosts, in add order: right cluster, centre pill, back, then the panels and the inline pinned bubble",
        "The panel glass is 1 pt narrower on each side than the panel stack (ChatHeaderController.glassTargetFrame)",
        "Every ghost is LiquidGlassView(cornerRadius 20, hasShadow, hasBorder) tinted with the chat theme background at 0.4 and themed with the chat theme",
        "A hidden ghost draws nothing: back without a back button, the cluster with no buttons, the pill at zero width, the panel glass at zero height",
        "On removal the panel glass leaves with the panels (0.2 s, mergeGlassOnRemoval); the bubble ghosts hide at once",
        "The ghost frames follow the bubbles' layout transition (setGhostFrame with the same duration and curve)",
        "The glass never takes clicks or VoiceOver focus: the legacy controls above it keep them",
    ]

    private func region(_ id: String, _ frame: CGRect, glassInset: CGFloat = 0, exit: String = "") -> Value {
        .record(["id": .string(id),
                 "gx": .double(frame.minX + glassInset), "gy": .double(frame.minY), "gw": .double(frame.width - glassInset * 2), "gh": .double(frame.height),
                 "exit": .string(exit)])
    }

    private var bar: [Value] {
        [
            region("cluster", CGRect(x: 468, y: 12, width: 120, height: 40)),
            region("pill", CGRect(x: 62, y: 12, width: 396, height: 40)),
            region("back", CGRect(x: 12, y: 12, width: 40, height: 40)),
        ]
    }

    private func load(glass: Bool = true, regions: [Value]? = nil, appearance: String = "", duration: Double = 0, curve: String = "easeOut") throws -> (LoomRuntime, (Value) -> Void) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chat.header.stack.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let initial: [Value] = regions ?? bar + [region("panels", CGRect(x: 12, y: 62, width: 576, height: 36), glassInset: 1, exit: "|fade/0.2")]
        var pushPanel: ((Value) -> Void)?
        let record: ([Value]) -> Value = { regions in
            .record(["height": .double(98), "glass": .bool(glass), "tint": .list([.double(1), .double(1), .double(1), .double(0.4)]), "appearance": .string(appearance),
                     "duration": .double(duration), "curve": .string(curve), "regions": .list(regions)])
        }
        libraries.implementSource("chatHeader.panel") { _, _, push in
            pushPanel = push
            push(record(initial))
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(600))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 98))
        let update: (Value) -> Void = { value in
            guard case let .list(regions) = value else { return }
            pushPanel?(record(regions))
            _ = runtime.flush()
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 98))
        }
        return (runtime, update)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func members(_ root: Element) -> [String] {
        guard let group = element("glassGroup", in: root) else { return [] }
        var ids: [String] = []
        group.forEachDescendant { element in
            if element.style.id.hasPrefix("glass.") { ids.append(String(element.style.id.dropFirst("glass.".count))) }
        }
        return ids
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[key]
    }

    func testMembersFollowLegacyAddOrderInOneBlendingGroup() throws {
        let (runtime, _) = try load(regions: bar + [
            region("panels", CGRect(x: 12, y: 62, width: 576, height: 36), glassInset: 1, exit: "|fade/0.2"),
            region("pinned", CGRect(x: 300, y: 12, width: 158, height: 40), exit: "|fade/0.2"),
        ])
        let group = try XCTUnwrap(element("glassGroup", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(group.style.glassGroup, 5, legacyBehaviors[0])
        XCTAssertEqual(members(runtime.root), ["cluster", "pill", "back", "panels", "pinned"], legacyBehaviors[0])
        XCTAssertEqual(group.frame, CGRect(x: 0, y: 0, width: 600, height: 98), legacyBehaviors[0])
    }

    func testMemberFramesAndPanelInset() throws {
        let (runtime, _) = try load()
        XCTAssertEqual(try XCTUnwrap(element("glass.cluster", in: runtime.root)).frame, CGRect(x: 468, y: 12, width: 120, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.pill", in: runtime.root)).frame, CGRect(x: 62, y: 12, width: 396, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.back", in: runtime.root)).frame, CGRect(x: 12, y: 12, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.panels", in: runtime.root)).frame, CGRect(x: 13, y: 62, width: 574, height: 36), legacyBehaviors[1])
    }

    func testGlassLooksLikeTheLegacyGhost() throws {
        let (runtime, _) = try load(appearance: "dark")
        for id in ["cluster", "pill", "back", "panels"] {
            let backdrop = try XCTUnwrap(element("glass." + id, in: runtime.root)).style.backdrop
            XCTAssertEqual(field(backdrop, "material"), .string("glass"), legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "radius")?.asDouble, 20, legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "tint"), .list([.double(1), .double(1), .double(1), .double(0.4)]), legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "appearance"), .string("dark"), legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "shadow"), .bool(true), legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "border"), .bool(true), legacyBehaviors[2])
            XCTAssertEqual(field(backdrop, "fadesOut"), .bool(true), legacyBehaviors[4])
            XCTAssertNotEqual(field(backdrop, "interactive"), .bool(true), legacyBehaviors[6])
        }
    }

    func testHiddenBubblesHaveNoGlass() throws {
        let (runtime, update) = try load()
        update(.list([region("pill", CGRect(x: 12, y: 12, width: 576, height: 40))]))
        XCTAssertEqual(members(runtime.root), ["pill"], legacyBehaviors[3])
        XCTAssertNil(element("glass.back", in: runtime.root), legacyBehaviors[3])
        XCTAssertNil(element("glass.panels", in: runtime.root), legacyBehaviors[3])
    }

    func testOnlyPanelGlassFadesOut() throws {
        let (runtime, _) = try load(regions: bar + [
            region("panels", CGRect(x: 12, y: 62, width: 576, height: 36), glassInset: 1, exit: "|fade/0.2"),
            region("pinned", CGRect(x: 300, y: 12, width: 158, height: 40), exit: "|fade/0.2"),
        ])
        for id in ["cluster", "pill", "back"] {
            XCTAssertEqual(try XCTUnwrap(element("glass." + id, in: runtime.root)).style.transition, "", legacyBehaviors[4])
        }
        for id in ["panels", "pinned"] {
            XCTAssertEqual(try XCTUnwrap(element("glass." + id, in: runtime.root)).style.transition, "|fade/0.2", legacyBehaviors[4])
        }
    }

    func testFramesFollowTheLayoutTransition() throws {
        let (runtime, _) = try load(duration: 0.3, curve: "cubic-bezier(0.5, 1.1333333, 1, 1)")
        let back = try XCTUnwrap(element("glass.back", in: runtime.root))
        XCTAssertEqual(back.style.animation, 0.3, accuracy: 0.0001, legacyBehaviors[5])
        XCTAssertNotNil(back.style.animationCurve, legacyBehaviors[5])
    }

    func testNoGroupWithoutGlass() throws {
        let (runtime, _) = try load(glass: false)
        XCTAssertNil(element("glassGroup", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(runtime.root.style.accessibilityRole, "none", legacyBehaviors[6])
    }
}
