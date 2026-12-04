import XCTest
import InputDataUI
import LoomCore
import LoomUI
import TelegramTheme
@testable import AlertsUI

final class AlertsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "alerts.lockdown_confirm",
        "alerts.progress_modal",
        "alerts.modal",
    ]

    override func setUp() {
        super.setUp()
        AlertsTestTheme.installIfNeeded()
    }

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesAlertsScreensWithBundledDocuments() throws {
        AlertsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertFalse(entry.requiresAccount, id)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testFullHeaderConfirmationsRegisterWithAScopedLibrary() {
        let libraries = LoomLibraries()
        XCTAssertNil(libraries.function("ui.confirm", kind: .action))

        libraries.useFullHeaderConfirmations(fallbackWindow: nil)

        XCTAssertNotNil(libraries.function("ui.confirm", kind: .action))
        libraries.implementAsync("ui.confirm") { _, call in call.reply(.bool(false)) }
        XCTAssertFalse(libraries.unimplemented.contains("ui.confirm"))
    }

    func testTextNoticeDoesNotReserveAnActionFrameForAnEmptyButton() throws {
        let session = ProgressModalLoomLibrary.Session(
            kind: .text(text: "", title: "", button: "", forceDark: false, callback: nil)
        )
        let notice = session.computeRecord()

        XCTAssertEqual(notice.size.width, 20)
        XCTAssertEqual(notice.size.height, 25)
        guard case let .record(fields) = notice.value else {
            XCTFail("Expected a text notice")
            return
        }
        XCTAssertEqual(fields["buttonWidth"], .double(0))
        XCTAssertEqual(fields["buttonSpans"], .list([]))
    }

    func testHostedTextNoticeSizesItsPaneAndCentersTheBody() {
        let body = HostedTextNoticeLoomLibrary.Label(size: CGSize(width: 200, height: 30), spans: .list([]), accessibilityValue: "Body")
        let title = HostedTextNoticeLoomLibrary.Label(size: CGSize(width: 120, height: 16), spans: .list([]), accessibilityValue: nil)

        let plain = HostedTextNoticeLoomLibrary.Content(title: nil, body: body)
        XCTAssertEqual(plain.size, CGSize(width: 220, height: 50))
        XCTAssertEqual(plain.bodyY(in: 50), 10)
        XCTAssertEqual(body.record, .record([
            "width": .double(200),
            "height": .double(30),
            "spans": .list([]),
            "spoken": .string("Body"),
        ]))

        let titled = HostedTextNoticeLoomLibrary.Content(title: title, body: body)
        XCTAssertEqual(titled.size, CGSize(width: 220, height: 71))
        XCTAssertEqual(titled.bodyY(in: 71), 31)
        XCTAssertEqual(title.record, .record([
            "width": .double(120),
            "height": .double(16),
            "spans": .list([]),
            "spoken": .string(""),
        ]))
    }

    func testLoomRegionHeaderAndFooterAreHostedWithoutTableRows() {
        let region = ModalAlertData.LoomRegion(source: .bundled(id: "alerts.modal", bundle: .main), state: ["title": .string("a")], height: 80)
        var data = ModalAlertData(info: "info")
        data.header = .init(id: "header", loom: region)
        data.footer = .init(id: "footer", loom: region)
        let session = ModalAlertLoomLibrary.Session(data: data, presentation: theme, layout: nil, onDeinit: nil)

        XCTAssertEqual(session.rowKey(for: .header), "modalAlert:header:0")
        XCTAssertEqual(session.rowKey(for: .footer), "modalAlert:footer:0")
        XCTAssertEqual(session.region(for: .header)?.height(300), 80)
        XCTAssertEqual(session.region(for: .footer)?.state["title"], .string("a"))
        XCTAssertNil(session.rowItem(for: .header, key: session.rowKey(for: .header), width: 300))
        XCTAssertNil(session.rowItem(for: .footer, key: session.rowKey(for: .footer), width: 300))
    }

    private func mediaElement(_ key: String) throws -> Element {
        let document = Document(nodes: [Node(kind: .vstack, children: [1]), Node(kind: .media, props: [
            Prop(.image, .constant(.string(key))),
            Prop(.id, .constant(.string("media")))
        ])])
        let runtime = LoomRuntime(document: document)
        var found: Element?
        runtime.root.forEachDescendant { if $0.kind == .media { found = $0 } }
        return try XCTUnwrap(found)
    }

    func testLoomRegionMediaUsesRegionControlAndMeasure() throws {
        let region = ModalAlertData.LoomRegion(source: .bundled(id: "alerts.modal", bundle: .main), height: { $0 / 2 })
        var data = ModalAlertData(info: "info")
        data.header = .init(id: "header", loom: region)
        let screen = ModalAlertLoomLibrary.make(data: data, presentation: theme, layout: nil, takeNewData: nil, onDeinit: nil)
        let element = try mediaElement("modalAlert:header:0")

        XCTAssertTrue(screen.media(element, { _ in }) is ModalAlertLoomRegionControl)
        XCTAssertEqual(screen.mediaMeasure(element, 300), CGSize(width: 300, height: 150))
    }

    func testApplyWithUnchangedRegionIdKeepsKeys() {
        let region = ModalAlertData.LoomRegion(source: .bundled(id: "alerts.modal", bundle: .main), state: ["title": .string("a")], height: 80)
        var data = ModalAlertData(info: "info")
        data.header = .init(id: "header", loom: region)
        data.footer = .init(id: "footer", loom: region)
        let session = ModalAlertLoomLibrary.Session(data: data, presentation: theme, layout: nil, onDeinit: nil)

        var updated = data
        var changed = region
        changed.state = ["title": .string("b")]
        updated.header = .init(id: "header", loom: changed)
        updated.footer = .init(id: "footer", loom: changed)
        session.apply(updated)

        XCTAssertEqual(session.rowKey(for: .header), "modalAlert:header:0")
        XCTAssertEqual(session.rowKey(for: .footer), "modalAlert:footer:0")
        XCTAssertEqual(session.region(for: .header)?.state["title"], .string("b"))
    }
}
