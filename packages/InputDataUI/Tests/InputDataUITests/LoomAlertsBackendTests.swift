import ColorPalette
import LoomCore
import LoomUI
import TelegramTheme
import XCTest
@testable import InputDataUI

final class LoomAlertsBackendTests: XCTestCase {
    override func setUp() { UITestBootstrap.install() }

    private func session(_ data: ModalAlertData, completion: @escaping (ModalAlertResult) -> Void = { _ in }, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil) -> ModalAlertHostBackend.Session {
        ModalAlertHostBackend.Session(ModalAlertRequest(data: data, presentation: theme, completion: completion, cancel: cancel, onDeinit: onDeinit, takeNewData: nil))
    }

    func testEachAnswerReachesItsOwnHandlerAndClosingReportsOnce() {
        var answers: [String] = []
        let alert = session(ModalAlertData(title: "Title", info: "Info"), completion: { answers.append("ok \($0.selected[0] == true)") }, cancel: { answers.append("cancel") }, onDeinit: { answers.append("closed") })
        alert.finish(.record(["action": .string("confirm"), "selected": .list([.bool(true)])]))
        alert.finish(.record(["action": .string("confirm")]))
        alert.finish(.record(["action": .string("third")]))
        alert.finish(.record(["action": .string("cancel")]))
        alert.finish(.record(["action": .string("unknown")]))
        alert.close()
        alert.close()
        XCTAssertEqual(answers, ["ok true", "ok false", "ok true", "cancel", "closed"])
    }

    func testNewDataRaisesTheRevisionUntilTheAlertCloses() {
        let alert = session(ModalAlertData(title: "First", info: ""))
        alert.apply(ModalAlertData(title: "Second", info: ""))
        guard case let .record(shown) = alert.makeRecord() else { return XCTFail("no record") }
        XCTAssertEqual(shown["title"], .string("Second"))
        XCTAssertEqual(shown["revision"], .int(2))
        alert.close()
        alert.apply(ModalAlertData(title: "Third", info: ""))
        XCTAssertEqual(alert.data.title, "Second")
    }

    func testAQuestionBelowAFullHeaderFollowsTheTheme() throws {
        let first = theme, environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        defer { telegramUpdateTheme(first, animated: false) }
        var data = ModalAlertData(title: "Log out?", info: ""); data.fullHeader = true
        let modal = try XCTUnwrap(LoomScreens.modal("alerts.modal", environment: environment, native: ["alert": session(data)]))
        telegramUpdateTheme(first.withUpdatedColors(darkPalette), animated: false)
        XCTAssertNil(modal.presentation)
        XCTAssertEqual(recordFields(modal.screen.slotValue("data"))["dark"], .bool(true))
    }

#if os(macOS)
    func testATableFooterMeasuresItsRowsFromTheDocument() {
        let row = ModalAlertData.TableRow(title: "Fee", value: "10")
        let one = LoomAlertsBackend.makeTableFooterRegion(rows: [row], titleColor: nil, onEvent: nil)
        let two = LoomAlertsBackend.makeTableFooterRegion(rows: [row, row], titleColor: nil, onEvent: nil)
        let heights = [one, two].map { $0.height?(300) ?? 0 }
        XCTAssertGreaterThan(heights[0], 0)
        XCTAssertGreaterThan(heights[1], heights[0])
    }
#endif
}
