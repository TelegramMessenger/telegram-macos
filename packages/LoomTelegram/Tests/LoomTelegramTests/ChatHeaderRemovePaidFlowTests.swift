import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderRemovePaidFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The fee notice (13 grayText, centred, the star inline) sits 5 pt from the top",
        "Remove Fee (13 medium, sized to its title, centred) sits 5 pt from the bottom of the 40 pt panel and asks for confirmation",
    ]

    func testNoticeAndRemoveFee() throws {
        var taps: [String] = []
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.removepaid.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["spans": .list([.record(["text": .string("Anna must pay ")]), .record(["text": .string("🤡"), "emoji": .string("image:star_small")]), .record(["text": .string(" 10 for each message to you.")])]), "text": .string("Anna must pay 10 for each message to you.")]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 40))
        var button: Element?
        var notice: Element?
        runtime.root.forEachDescendant { e in
            if e.style.id == "removeFee" { button = e }
            if e.kind == .text, notice == nil { notice = e }
        }
        let removeFee = try XCTUnwrap(button)
        XCTAssertEqual(removeFee.frame.maxY, 35, accuracy: 0.5, legacyBehaviors[1])
        XCTAssertEqual(removeFee.frame.midX, 190, accuracy: 1, legacyBehaviors[1])
        XCTAssertEqual(try XCTUnwrap(notice?.parent).frame.minY, 5, accuracy: 0.5, legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(removeFee.style.onTap), on: removeFee)
        _ = runtime.flush()
        XCTAssertEqual(taps, ["removeFee"], legacyBehaviors[1])
    }
}
