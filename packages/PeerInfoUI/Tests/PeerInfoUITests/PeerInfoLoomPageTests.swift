import AppKit
import HostedRows
import InputDataUI
import LoomCore
import LoomAppKit; import FoundationUtils; import Colors
import LoomTelegram
import LoomUI
import XCTest
@testable import PeerInfoUI

final class PeerInfoLoomPageTests: XCTestCase {
    private final class WidgetRow: HostedRowItem, PeerInfoBotProfileWidgetRow {
        var value: CGFloat
        var refreshes = 0
        var adopted: [PeerInfoBotProfileWidgetRow] = []
        let control = LoomDocumentModalView.HostedControl(view: NSView())
        init(_ id: Int, height: CGFloat) {
            value = height
            super.init(NSMakeSize(400, 0), stableId: AnyHashable(id))
        }
        override var height: CGFloat { value }
        override var accessibilityLabel: String? { "Widget \(stableId)" }
        func updateViewport(height: CGFloat) {}
        func mountWidget() -> LoomNativeControl? { control }
        func refreshWidget() { refreshes += 1 }
        func adoptWidget(from previous: PeerInfoBotProfileWidgetRow) { adopted.append(previous) }
    }

    func testMergeUpdateHeightNoteDeleteVisibilityAndScrollListeners() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 500))
        var heard = 0
        let listener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { _ in heard += 1 }
        page.addScroll(listener: listener)
        let rows = [StubHostedRow(1, height: 300), StubHostedRow(2, height: 96), StubHostedRow(3, height: 504)]
        page.peerInfoMerge(peerInfoInsert(rows))
        XCTAssertEqual(heard, 1)
        XCTAssertTrue(rows.allSatisfy { $0.owner === page && $0.scrollHost === page })
        XCTAssertEqual(rows.map(\.index), [0, 1, 2])
        XCTAssertEqual(page.rectOf(item: rows[0]), NSMakeRect(0, 0, 400, 300))
        XCTAssertEqual(page.rectOf(item: rows[1]), NSMakeRect(0, 300, 400, 96))
        XCTAssertEqual(page.rectOf(item: rows[2]), NSMakeRect(0, 396, 400, 504))
        XCTAssertTrue(page.item(stableId: AnyHashable(2)) === rows[1])
        XCTAssertEqual(page.rowOwnerVisibleRows(), NSMakeRange(0, 3))
        XCTAssertEqual(page.liveDocumentOffset.y, 0)

        let updated = StubHostedRow(2, height: 140)
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(1, updated)]))
        XCTAssertNil(rows[1].owner)
        XCTAssertTrue(updated.owner === page && page.item(stableId: AnyHashable(2)) === updated)
        XCTAssertEqual(page.rectOf(item: rows[2]).minY, 440)

        rows[0].value = 360
        rows[0].noteHeightOfRow()
        XCTAssertEqual(page.rectOf(item: updated).minY, 360)

        page.removeScroll(listener: listener)
        let beforeDelete = heard
        page.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))
        XCTAssertEqual(heard, beforeDelete)
        XCTAssertNil(rows[0].owner)
        XCTAssertNil(page.item(stableId: AnyHashable(1)))
        XCTAssertEqual([updated.index, rows[2].index], [0, 1])
        XCTAssertEqual(page.rectOf(item: rows[2]), NSMakeRect(0, 140, 400, 504))
    }

    func testWidgetRowsRefreshAdoptMountControlAndCarryLabel() throws {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let plain = StubHostedRow(1, height: 120)
        let widget = WidgetRow(2, height: 300)
        let below = WidgetRow(3, height: 96)
        page.peerInfoMerge(peerInfoInsert([plain, widget, below]))
        XCTAssertNil(page.rowOwnerView(for: widget, makeIfNecessary: true))
        XCTAssertNil(page.rowControl(media: PeerInfoLoomPage.media(1), size: NSMakeSize(400, 120)))
        XCTAssertTrue(page.rowControl(media: PeerInfoLoomPage.media(2), size: NSMakeSize(400, 300)) === widget.control)
        let labels = try XCTUnwrap(page.rowsValue().asList).compactMap { row -> String? in
            guard case let .record(fields) = row else { return nil }
            return fields["label"]?.asString
        }
        XCTAssertEqual(labels, ["Widget 2", "Widget 3"])

        widget.value = 520
        widget.noteHeightOfRow(animated: true)
        XCTAssertEqual(widget.refreshes, 1)
        XCTAssertEqual(below.refreshes, 0)
        XCTAssertEqual(page.rectOf(item: below).minY, 640)
        widget.redraw(animated: false)
        XCTAssertEqual(widget.refreshes, 2)

        let replaced = WidgetRow(2, height: 300)
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(1, replaced)]))
        XCTAssertTrue(replaced.adopted.count == 1 && replaced.adopted.first === widget)
        replaced.value = 360
        replaced.noteHeightOfRow(animated: true)
        XCTAssertEqual(widget.refreshes, 2)
        XCTAssertEqual(replaced.refreshes, 1)
        XCTAssertEqual(page.rectOf(item: below).minY, 480)
    }

    func testAttachedPageFollowsSizeAndPublishesInlineHeaderScroll() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: NSMakeRect(12, 28, 400, 600))
        let row = StubHostedRow(1, height: 300)
        page.peerInfoMerge(peerInfoInsert([row]))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        let screen = try XCTUnwrap(page.screen)
        let screenView = try XCTUnwrap(screen.view as? View)
        let view = try XCTUnwrap(screen.loomView)
        XCTAssertEqual(screenView.frame, NSMakeRect(12, 28, 400, 600))
        XCTAssertEqual(screenView.autoresizingMask, [])
        XCTAssertEqual(screenView.layer?.masksToBounds, true)
        XCTAssertNotNil(view.hostHitTest); XCTAssertNotNil(view.onHostPrimaryPointer)
        XCTAssertNotNil(view.onHostSecondaryPointer); XCTAssertNotNil(view.onWindowChange)
        let notch = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        XCTAssertEqual(view.onUnconsumedScrollWheel?(notch), true)

        var viewportChanges = 0
        let stop = page.peerInfoObserveViewport { viewportChanges += 1 }
        defer { stop() }
        screenView.setFrameSize(NSMakeSize(500, 600))
        XCTAssertEqual(view.frame.size, NSMakeSize(500, 600))
        XCTAssertEqual(page.rowOwnerWidth, 500)
        XCTAssertEqual(page.rectOf(item: row).width, 500)
        XCTAssertGreaterThanOrEqual(viewportChanges, 1)

        screen.set("rows", .list([.record(["id": .int(1), "media": .string("header"), "height": .int(100)]),
                                  .record(["id": .int(2), "media": .string("below"), "height": .int(1000), "separator": .bool(true)])]))
        screen.set("header", .record(["media": .string("header"), "height": .int(100), "width": .int(400), "viewportH": .int(600)]))
        screen.set("inlineHeaderIdentity", .record(["top": .int(30), "cx": .int(200), "nameY": .int(40), "statusY": .int(60), "scale": .int(2),
                                                    "inlineNameW": .int(220), "inlineNameH": .int(18),
                                                    "name": .record(["w": .int(220), "h": .int(18), "spans": .list([.record(["text": .string("Name")])])])]))
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(view.element(id: "peerHeader:identity:name")).frame.minY, 58)
        view.scroll(try XCTUnwrap(view.firstScroll()), toOffset: 22.5, animated: false)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "pageScroll")?.asDouble, 22.5)
        XCTAssertEqual(try XCTUnwrap(view.element(id: "peerHeader:identity:name")).frame.minY, 35.5)
    }

    func testPersonalChannelStatusLoadsCurrentPeerKeyAcrossReuseAndThemes() throws {
        func data(peerId: String, status: Bool, dark: Bool) -> Value {
            let row: Value = .record([
                "id": "r0", "index": 0, "kind": "personalChannel", "height": 98, "cardY": 29,
                "layoutWidth": 280, "leftInset": 14, "rightInset": 14, "loading": false,
                "avatar": .record(["image": .string("peer:" + peerId)]),
                "header": .record(["text": "PERSONAL CHANNEL", "spans": .list([.record(["text": "PERSONAL CHANNEL"])]), "width": 140, "height": 14]),
                "title": .record(["text": "Channel", "spans": .list([.record(["text": "Channel"])]), "width": 90, "height": 16]),
                "status": status ? .record(["peerId": .string(peerId), "width": 20, "height": 20]) : .null,
                "subscribers": .null, "preview": .null, "date": .null,
            ])
            return .record([
                "rows": .list([row]), "width": 280, "resizeDuration": 0, "icon": dark ? "white" : "",
                "fill": dark ? "#1c1c1eff" : "#ffffffff", "separator": dark ? "#ffffff26" : "#eaeaeaff",
            ])
        }

        let first = "9007199254740993", second = "9007199254740999"
        let runtime = LoomRuntime(document: try PeerInfoLoomRowsItem.source.bundledDocument(),
                                  initialState: ["data": data(peerId: first, status: true, dark: false)],
                                  libraries: LoomLibraries([LoomTelegramLibraries.ui]), trust: .app)
        runtime.activateSources()

        func statusElement() -> Element? {
            _ = runtime.flush()
            var found: Element?
            runtime.root.forEachDescendant { if $0.style.id == "status:r0" { found = $0 } }
            return found
        }

        XCTAssertEqual(try XCTUnwrap(statusElement()).style.image, "peerStatus:\(first):big:tint=accent")
        for (peerId, dark) in [(first, true), (second, true), (second, false), (first, false)] {
            runtime.set("data", data(peerId: peerId, status: true, dark: dark))
            XCTAssertEqual(try XCTUnwrap(statusElement()).style.image, "peerStatus:\(peerId):big:tint=accent")
        }
        runtime.set("data", data(peerId: first, status: false, dark: false))
        XCTAssertNil(statusElement())
    }

    func testPeerRowHexColors() {
        let samples: [(NSColor, String)] = [
            (NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8), "#ff0080cc"),
            (NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1), "#00ff00ff"),
            (.white, "#ffffffff"), (.black, "#000000ff"), (.clear, "#00000000"),
            (NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2))), "#00000000"),
        ]
        for (color, expected) in samples { XCTAssertEqual(PeerInfoLoomRowsItem.hex(color), expected) }
    }
}
