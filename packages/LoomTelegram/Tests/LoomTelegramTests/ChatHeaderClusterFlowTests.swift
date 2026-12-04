import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderClusterFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The visible buttons (call, forum sidebar, search, more) are 40 pt icons centred in the cluster, which is count * 40 + 8 wide when more than one shows",
        "A click picks the button by equal segments of the cluster width (RightActionsCluster.dispatchClick) and runs its handler",
        "Each button is a VoiceOver button with the legacy label and value (the forum toggle reads Selected / Not Selected)",
        "Done mode fills the cluster with the accent capsule (opacity 1, else 0)",
    ]

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private final class Calls {
        var taps: [String] = []
    }

    private func button(_ id: String, _ label: String, _ value: String = "") -> Value {
        .record(["id": .string(id), "icon": .string(""), "w": .double(24), "h": .double(24), "label": .string(label), "value": .string(value)])
    }

    private func run(_ buttons: [Value], done: Bool, width: CGFloat, calls: Calls) throws -> Element {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.cluster.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["buttons": .list(buttons), "done": .bool(done), "duration": .double(0.2)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: 40))
        for id in ["call", "forum", "search", "menu"] {
            if let target = element(id, in: runtime.root) {
                runtime.perform(action: try XCTUnwrap(target.style.onTap), on: target)
                _ = runtime.flush()
            }
        }
        return runtime.root
    }

    func testSegmentsDispatchEveryButton() throws {
        let calls = Calls()
        let root = try run([button("call", "Call"), button("forum", "Topics", "Not Selected"), button("search", "Search"), button("menu", "More")], done: false, width: 168, calls: calls)
        XCTAssertEqual(calls.taps, ["call", "toggleForum", "search", "clusterMenu"], legacyBehaviors[1])
        let forum = try XCTUnwrap(element("forum", in: root))
        XCTAssertEqual(forum.frame.minX, 42, legacyBehaviors[1])
        XCTAssertEqual(forum.frame.width, 42, legacyBehaviors[1])
        XCTAssertEqual(forum.style.accessibilityLabel, "Topics", legacyBehaviors[2])
        XCTAssertEqual(forum.style.accessibilityValue, .string("Not Selected"), legacyBehaviors[2])
        var icons: [CGFloat] = []
        root.forEachDescendant { element in
            guard element.kind == .image else { return }
            var x: CGFloat = 0
            var current: Element? = element
            while let e = current {
                x += e.frame.minX + e.style.offsetX
                current = e.parent
            }
            icons.append(x)
        }
        XCTAssertEqual(icons, [12, 52, 92, 132], legacyBehaviors[0])
    }

    func testDoneModeShowsOnlyTheDoneButton() throws {
        let calls = Calls()
        let root = try run([button("menu", "Done")], done: true, width: 40, calls: calls)
        XCTAssertEqual(calls.taps, ["clusterMenu"], legacyBehaviors[3])
        XCTAssertEqual(try XCTUnwrap(element("doneFill", in: root)).style.opacity, 1, legacyBehaviors[3])
        let idle = try run([button("search", "Search"), button("menu", "More")], done: false, width: 88, calls: Calls())
        XCTAssertEqual(try XCTUnwrap(element("doneFill", in: idle)).style.opacity, 0, legacyBehaviors[3])
    }
}
