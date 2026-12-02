import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderActionsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Add Contact / Block / Unarchive, Report Spam / Block Bot / Unarchive, Share My Info and Set Profile Photo are 13 pt TextButtons that share the panel width equally (floored), one line each",
        "The buttons are as tall as the panel minus the 1 pt border (Share My Info is centred in the whole 36 pt)",
        "With Block Bot the button area ends 8 pt before the dismiss cross",
        "A click on a button runs its legacy action",
        "The dismiss cross sits 10 pt from the trailing edge and hides the peer status panel",
        "Share My Info's button is sized to its title and centred (sizeToFit + centerFrame): the space beside it is the panel, not the button",
        "Report with an emoji status: the 66 pt panel adds the 12 pt grey CustomStatus.ReportSpam line (the status emoji inline, Telegram Premium as a medium link) 5 pt above the bottom, wrapped to the width minus 80 and centred; the link opens Premium",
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
        var dismissed = 0
    }

    private func run(_ panel: Value, width: CGFloat = 380) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.actions.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        libraries.implementAction("chatHeader.dismiss") { _, _ in calls.dismissed += 1 }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: width, height: 36))
        return (runtime, calls)
    }

    private func button(_ id: String, _ title: String, _ color: String) -> Value {
        .record(["id": .string(id), "title": .string(title), "color": .string(color), "icon": .string(""), "highlight": .string("")])
    }

    func testButtonsShareTheWidthAndTap() throws {
        let panel: Value = .record(["buttons": .list([button("add", "Add Contact", "text"), button("block", "Block User", "red")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(35)])
        let (runtime, calls) = try run(panel)
        let add = try XCTUnwrap(element("add", in: runtime.root))
        let block = try XCTUnwrap(element("block", in: runtime.root))
        XCTAssertEqual(add.frame.size, CGSize(width: 190, height: 35), legacyBehaviors[1])
        XCTAssertEqual(block.frame.minX, 190, legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(block.style.onTap), on: block)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["blockContact"], legacyBehaviors[3])
        let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(dismiss.style.onTap), on: dismiss)
        _ = runtime.flush()
        XCTAssertEqual(calls.dismissed, 1, legacyBehaviors[4])
    }

    func testAreaInsetBeforeDismiss() throws {
        let panel: Value = .record(["buttons": .list([button("report", "Report Spam", "red"), button("blockBot", "Block Bot", "red")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(34), "height": .double(35)])
        let (runtime, _) = try run(panel)
        let report = try XCTUnwrap(element("report", in: runtime.root))
        XCTAssertEqual(report.frame.width, 173, legacyBehaviors[2])
    }

    func testShareInfoButtonFitsItsTitle() throws {
        let panel: Value = .record(["buttons": .list([button("share", "Share My Contact Info", "text")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(36), "fit": .bool(true)])
        let (runtime, calls) = try run(panel)
        let share = try XCTUnwrap(element("share", in: runtime.root))
        XCTAssertLessThan(share.frame.width, 380, legacyBehaviors[5])
        XCTAssertEqual(share.frame.midX, 190, accuracy: 1, legacyBehaviors[5])
        runtime.perform(action: try XCTUnwrap(share.style.onTap), on: share)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["shareContact"], legacyBehaviors[3])
    }

    func testReportStatusLineLinksToPremium() throws {
        let status: Value = .list([
            .record(["text": .string("This account uses ")]),
            .record(["text": .string("🤡"), "emoji": .string("5373141891321699086")]),
            .record(["text": .string(" as a custom status next to its name. Such emoji statuses are available to all subscribers of ")]),
            .record(["text": .string("Telegram Premium"), "weight": .string("medium"), "color": .string("link"), "link": .string("premium")]),
            .record(["text": .string(".")]),
        ])
        let panel: Value = .record(["buttons": .list([button("report", "Report Spam", "red")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(25), "areaInset": .double(0), "height": .double(65), "status": status, "statusY": .double(31)])
        let (runtime, calls) = try run(panel)
        let line = try XCTUnwrap(element("status", in: runtime.root))
        XCTAssertLessThanOrEqual(line.frame.width, 300, legacyBehaviors[6])
        XCTAssertEqual(line.style.font.size, 12, legacyBehaviors[6])
        runtime.perform(action: try XCTUnwrap(line.style.onLink), on: line, arguments: [.string("premium")])
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["profilePremium"], legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(element("report", in: runtime.root)).frame.height, 65, legacyBehaviors[1])
    }
}
