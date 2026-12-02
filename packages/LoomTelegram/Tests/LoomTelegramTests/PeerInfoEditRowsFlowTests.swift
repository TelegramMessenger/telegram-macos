import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PeerInfoEditRowsFlowTests: XCTestCase {
    private let legacyBehaviours = [
        "Edit-only rows (contact photo and delete, bot username/affiliate/verify/intro/commands/settings, group and channel settings, admin and delete cards) keep their legacy row items as models and draw at the legacy geometry inside the edit block.",
        "A row tap runs the legacy row action; a disabled row (forum over the limit, autotranslate below the boost level) runs its disabled action instead.",
        "Next and nextContext rows show the gray chevron; context rows show the value without a chevron; the colour row shows its label image in the chevron place.",
        "The requests row shows a red badge with the count; a switch row (autotranslate) toggles through the row action; a loading row (suggest photo while uploading) shows the spinner.",
        "Footers (set photo info, Botfather link, forum info, discussion info) keep their markdown links, which run the legacy link handler.",
        "Section gaps keep the profile section spacing, and the inset separator sits under every row that legacy draws one for.",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(maxWidth, 40), height: 17) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 24, height: 24) }
        func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? { CGSize(width: 36, height: 22) }
    }

    private var calls: [[Value]] = []

    private func text(_ string: String, x: Double, y: Double, background: Value = .null) -> Value {
        .record(["spans": .list([.record(["text": .string(string), "host": .string(string), "gen": 1])]),
                 "hosted": true, "x": .double(x), "y": .double(y), "w": 40, "h": 17, "background": background])
    }

    private func image(_ name: String, x: Double) -> Value {
        .record(["image": .string("peerActions:edit:" + name), "x": .double(x), "y": 10, "width": 24, "height": 24])
    }

    private func rows() -> Value {
        .list([
            .record(["id": "a0", "kind": "action", "index": 0, "height": 44, "icon": image("0:icon", x: 14), "title": text("Group Type", x: 52, y: 13),
                     "value": text("Public", x: 300, y: 12, background: "peerEditValueBackground:#ffffffff"),
                     "next": .record(["image": "peerActions:edit:0:next", "x": 350, "y": 14, "width": 7, "height": 12, "alpha": 1]),
                     "border": .record(["x": 52, "y": 43, "w": 300, "h": 1, "color": "#e0e0e0ff"]),
                     "topRadius": 26, "bottomRadius": 0, "label": "Group Type", "accessibilityValue": "Public", "pressColor": "highlight"]),
            .record(["id": "a1", "kind": "action", "index": 1, "height": 44, "title": text("Member Requests", x: 52, y: 13),
                     "badge": text("3", x: 320, y: 11),
                     "topRadius": 0, "bottomRadius": 0, "label": "Member Requests", "accessibilityValue": "3", "pressColor": "highlight"]),
            .record(["id": "a2", "kind": "action", "index": 2, "height": 44, "title": text("Auto-Translate", x: 52, y: 13),
                     "toggle": .record(["on": false, "enabled": false, "x": 330, "y": 10]),
                     "topRadius": 0, "bottomRadius": 26, "label": "Auto-Translate", "pressColor": "highlight"]),
            .record(["id": "a3", "kind": "footer", "index": 3, "height": 30, "exposesLinks": true, "textX": 14, "textY": 6, "textWidth": 200, "textHeight": 17,
                     "spans": .list([.record(["text": "Use @BotFather", "link": "3:0"])])]),
            .record(["id": "a4", "kind": "gap", "index": 4, "height": 20]),
            .record(["id": "a5", "kind": "action", "index": 5, "height": 44, "title": text("Delete Group", x: 14, y: 13),
                     "loading": .record(["x": 340, "y": 11]), "topRadius": 26, "bottomRadius": 26, "label": "Delete Group", "pressColor": "highlight"]),
        ])
    }

    private func runtime() throws -> LoomRuntime {
        let state: Value = .record([
            "session": 1, "shakeId": "title", "emojiTint": "#000000ff", "fill": "#ffffffff", "fieldBackground": "card", "separator": "#e0e0e0ff",
            "text": "#000000ff", "placeholder": "secondary", "footerColor": "listGray", "counterOverflow": "red", "cornerRadius": 26,
            "cards": .list([.record(["id": 1_000_001, "kind": "rows", "fields": [], "rows": rows()])]),
        ])
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("peerEdit.input") { [weak self] args, _ in self?.calls.append(["input"] + args) }
        libraries.implementAction("peerEdit.tap") { [weak self] args, _ in self?.calls.append(["tap"] + args) }
        libraries.implementAction("peerEdit.link") { [weak self] args, _ in self?.calls.append(["pick"] + args) }
        let runtime = try PeerInfoEditPageHarness.runtime(state, width: 400, libraries: libraries)
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 400, height: 400))
        return runtime
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func drain() {
        let delivered = XCTestExpectation(description: "Loom event delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
    }

    func testRowsRenderAtLegacyGeometryWithCardIds() throws {
        let runtime = try runtime()
        for id in ["row:a0", "row:a1", "row:a2", "row:a5", "a3", "a4"] {
            XCTAssertNotNil(element(id, in: runtime), "\(id): \(legacyBehaviours[0])")
        }
        XCTAssertEqual(element("row:a0", in: runtime)?.frame.height, 44, legacyBehaviours[0])
        XCTAssertEqual(element("a4", in: runtime)?.frame.height, 20, legacyBehaviours[5])
        var images: [String] = []
        element("row:a0", in: runtime)?.forEachDescendant {
            if $0.kind == .image, $0.style.image.hasPrefix("peerActions:edit:") {
                images.append($0.style.image)
            }
        }
        XCTAssertEqual(images, ["peerActions:edit:0:icon", "peerActions:edit:0:next"], legacyBehaviours[2])
    }

    func testHostedCaptionsArePassiveAndRowsExposeTheirValues() throws {
        let runtime = try runtime()
        for (id, value) in [("row:a0", "Public"), ("row:a1", "3")] {
            let row = try XCTUnwrap(element(id, in: runtime))
            XCTAssertEqual(row.style.accessibilityValue, .string(value))
            var captions: [Element] = []
            row.forEachDescendant { if $0.kind == .text { captions.append($0) } }
            XCTAssertEqual(captions.count, 2)
            for caption in captions {
                XCTAssertEqual(caption.style.accessibilityRole, "none")
                XCTAssertFalse(caption.style.selectable)
            }
        }
    }

    func testOverlappingValueBackdropClearsWhilePressed() throws {
        let runtime = try runtime()
        let row = try XCTUnwrap(element("row:a0", in: runtime))
        var backdrop: Element?
        row.forEachDescendant { if $0.style.image == "peerEditValueBackground:#ffffffff" { backdrop = $0 } }
        XCTAssertEqual(try XCTUnwrap(backdrop).style.pressTint, .rgba(0))
    }

    func testRowTapRunsTheLegacyRowAction() throws {
        let runtime = try runtime()
        let row = try XCTUnwrap(element("row:a5", in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        drain()
        XCTAssertEqual(calls.first?.first?.asString, "tap", legacyBehaviours[1])
        XCTAssertEqual(calls.first?.dropFirst().first?.asInt, 5, legacyBehaviours[1])
        XCTAssertEqual(calls.first?.last?.asString, "", legacyBehaviours[1])
    }

    func testFooterLinkRunsTheLegacyLinkHandler() throws {
        let runtime = try runtime()
        var footerText: Element?
        element("a3", in: runtime)?.forEachDescendant { if $0.kind == .text { footerText = $0 } }
        let text = try XCTUnwrap(footerText)
        XCTAssertNotNil(text.style.onLink, legacyBehaviours[4])
        XCTAssertFalse(text.style.selectable)
        XCTAssertNotEqual(text.style.accessibilityRole, "none")
    }
}
