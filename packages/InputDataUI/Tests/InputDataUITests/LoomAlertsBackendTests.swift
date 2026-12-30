import ColorPalette
import TelegramTheme
import XCTest
@testable import InputDataUI

private final class Reader: DesktopAccessibilitySource {
    var spoken: [String] = []
    func currentState() -> DesktopAccessibilityState { DesktopAccessibilityState(screenReaderEnabled: true) }
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func announce(_ text: String) { spoken.append(text) }
}

final class LoomAlertsBackendTests: XCTestCase {
    override func setUp() { UITestBootstrap.install() }

    private func session(_ data: ModalAlertData, completion: @escaping (ModalAlertResult) -> Void = { _ in }, cancel: @escaping () -> Void = {}, onDeinit: (() -> Void)? = nil) -> ModalAlertHostBackend.Session {
        ModalAlertHostBackend.Session(ModalAlertRequest(data: data, presentation: theme, completion: completion, cancel: cancel, onDeinit: onDeinit, takeNewData: nil))
    }

    func testEachAnswerReachesItsOwnHandlerAndClosingReportsOnce() {
        var answers: [String] = []
        let alert = session(ModalAlertData(title: "Title", info: "Info"), completion: { answers.append("ok \($0.selected[0] == true)") }, cancel: { answers.append("cancel") }, onDeinit: { answers.append("closed") })
        alert.finish(.record(["action": .string("confirm"), "selected": .list([.bool(true)])]))
        for action in ["confirm", "third", "cancel", "unknown"] { alert.finish(.record(["action": .string(action)])) }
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

    func testATableFooterMeasuresItsRowsFromTheDocument() throws {
        let row = ModalAlertData.TableRow(title: "Fee", value: "10")
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let heights = try [[row], [row, row]].map { rows in
            let region = LoomAlertsBackend.makeTableFooterRegion(rows: rows, titleColor: nil, onEvent: nil)
            let screen = try XCTUnwrap(LoomEmbeddedScreen(region.source, environment: environment, account: nil, frame: CGRect(x: 0, y: 0, width: 300, height: 0), state: region.state))
            return screen.view.measurePage(in: CGSize(width: 300, height: CGFloat.infinity)).height
        }
        XCTAssertGreaterThan(heights[0], 0)
        XCTAssertGreaterThan(heights[1], heights[0])
    }

    func testTheAlertMeasuresTheHeaderAQuestionNames() throws {
        let previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment), region = LoomAlertsBackend.makeTableFooterRegion(rows: [.init(title: "Fee", value: "10")], titleColor: nil, onEvent: nil)
        defer { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: { _ in LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) } })
        LoomAsk.registerHeader(region.source)
        let host = LoomAskHost(owner: self, images: nil, layers: nil, account: nil, trust: .app, send: { _, _ in })
        let header: Value = ["screen": .string(try XCTUnwrap(region.source.id)), "state": .record(LoomRecord(region.state))]
        let alert = session(LoomAsk.data(["header": header], appName: "", images: nil, host: host))
        XCTAssertGreaterThan(try XCTUnwrap(alert.regions.measure(alert, slot: .header, width: 300)).height, 0)
    }

    func testAToastWithNothingToPressLetsTheMouseThrough() throws {
        let window = UITestBootstrap.window(420, 420), content = try XCTUnwrap(window.contentView), page = LoomHostView(frame: content.bounds), previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        defer { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { look in LoomUIEnvironment { LoomUIContext(theme: look.colors.isDark ? .dark : .light, localize: { $0 }) } })
        content.addSubview(page)
        let reader = Reader(), usual = Platform.current
        Platform.install(Platform.headless(accessibility: DesktopAccessibility(source: reader)))
        defer { Platform.install(usual) }
        for pressable in [false, true] {
            let close = try XCTUnwrap(LoomAlertsBackend.presentToast(ToastRequest(text: "**Link** copied", title: pressable ? "Chat" : nil, button: pressable ? "Undo" : nil, callback: pressable ? { _ in } : nil), for: window))
            XCTAssertEqual(content.hitTest(CGPoint(x: content.bounds.midX, y: content.bounds.midY)) === page, !pressable, "pressable: \(pressable)")
            close(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        }
        XCTAssertEqual(reader.spoken, ["Link copied", "Chat. Link copied. Undo"])
        defer { LoomSkinHost.official = false; LoomModals.closeAll(in: window) }
        (LoomSkinHost.official, _, _) = (true, LoomModals.darkStages.add(window), LoomAlertsBackend.presentToast(ToastRequest(text: "Copied to Clipboard"), for: window))
        LoomAppUI.ask("Delete this story?", for: window)
        let boxes = LoomModals.controllers(in: window).compactMap { $0 as? LoomScreenModal }, question = try XCTUnwrap(boxes.last)
        XCTAssertEqual(boxes.map { $0.presentation != nil }, [false, true])
        XCTAssertEqual([question.screen.loomView?.theme.isDark, ModalChromeState.context(controller: question, interactions: nil).theme.isDark], [true, true])
    }
}
