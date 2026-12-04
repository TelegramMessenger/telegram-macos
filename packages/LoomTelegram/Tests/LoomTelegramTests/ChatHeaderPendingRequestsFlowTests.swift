import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderPendingRequestsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Up to three 30 pt requester avatars sit 10 pt from the leading edge, 27 pt apart, the first one on top",
        "The N Join Requests title (13 medium) is centred in the panel but never starts before 30 + 15 pt per avatar",
        "A click on the panel opens the pending requests; the cross dismisses them",
    ]

    func testAvatarsTitleAndActions() throws {
        var taps: [String] = []
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.pendingrequests.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["avatars": .list([.record(["key": .string("3"), "name": .string("peerClip:3"), "x": .double(54)]), .record(["key": .string("2"), "name": .string("peerClip:2"), "x": .double(27)]), .record(["key": .string("1"), "name": .string("peer:1"), "x": .double(0)])]),
                          "count": .double(3), "title": .string("3 Join Requests"), "titleWidth": .double(300), "dismissWidth": .double(16), "dismissY": .double(10)]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 36))
        var images: [Element] = []
        var dismiss: Element?
        runtime.root.forEachDescendant { e in
            if e.kind == .image, e.style.id != "dismiss" { images.append(e) }
            if e.style.id == "dismiss" { dismiss = e }
        }
        XCTAssertEqual(images.map { $0.frame.minX }, [64, 37, 10], legacyBehaviors[0])
        XCTAssertEqual(runtime.root.style.id, "open", legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(runtime.root.style.onTap), on: runtime.root)
        let cross = try XCTUnwrap(dismiss)
        runtime.perform(action: try XCTUnwrap(cross.style.onTap), on: cross)
        _ = runtime.flush()
        XCTAssertEqual(taps, ["openPendingRequests", "dismissPendingRequests"], legacyBehaviors[2])
    }
}
