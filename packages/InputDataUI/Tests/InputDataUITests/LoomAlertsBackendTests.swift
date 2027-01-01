import ColorPalette
import TelegramTheme
import TelegramUtils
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

    private func ask(_ spec: Value, _ question: LoomQuestion = LoomQuestion(), host: LoomAskHost? = nil, closed: (() -> Void)? = nil, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) -> LoomQuestion {
        let window = UITestBootstrap.window(500, 500), previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { look in LoomUIEnvironment { LoomUIContext(theme: look.colors.isDark ? .dark : .light, localize: { $0 }) } })
        addTeardownBlock { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1); LoomModals.closeAll(in: window); window.close() }
        LoomAsk.present(for: window, spec: spec, question: question, host: host, closed: closed) { reply(LoomAskAnswer($0)) }
        return question
    }
    private func shown(_ question: LoomQuestion, _ name: String) -> Value? {
        question.modal?.screen.platformView?.updateNow()
        return recordFields(question.modal?.screen.slotValue("data"))[name]
    }

    func testEachAnswerReachesTheAskerOnceAndClosingComesAfterIt() {
        var answers: [String] = []
        for result in [["action": "confirm", "selected": [true]], ["action": "third"], ["action": "cancel"], ["action": "unknown"]] as [Value] {
            let question = ask(["text": "Info"], closed: { answers.append("closed") }) { answers.append($0.button + ($0.checked ? " checked" : "") + ($0.dismissed ? " dismissed" : "")) }
            question.finish(result)
            question.finish(["action": "cancel"])
            question.close()
            question.close()
        }
        XCTAssertEqual(answers, ["ok checked", "closed", "third", "closed", "cancel", "closed", "cancel", "closed"])
        answers = []
        ask(["text": "Info"], closed: { answers.append("closed") }) { answers.append($0.dismissed ? "dismissed" : $0.button) }.close()
        XCTAssertEqual(answers, ["dismissed", "closed"])
    }

    func testNewWordsReachAnOpenQuestionUntilItIsAnswered() {
        let owner = NSObject(), host = LoomAskHost(owner: owner, images: nil, layers: nil, account: nil, trust: .untrusted, send: { _, _ in })
        let question = ask(["title": "First", "text": ""], host: host)
        XCTAssertEqual(shown(question, "title"), "First")
        XCTAssertTrue(LoomQuestion.open(for: owner) === question)
        question.update(["title": "Second", "text": ""])
        XCTAssertEqual([shown(question, "title"), shown(question, "revision")], ["Second", 2])
        question.finish(["action": "cancel"])
        XCTAssertNil(LoomQuestion.open(for: owner))
        question.update(["title": "Third", "text": ""])
        XCTAssertEqual(shown(question, "title"), "Second")
    }

    func testAQuestionBelowAFullHeaderFollowsTheTheme() {
        let first = theme
        defer { telegramUpdateTheme(first, animated: false) }
        let question = ask(["title": "Log out?", "text": "", "fullHeader": true])
        telegramUpdateTheme(first.withUpdatedColors(darkPalette), animated: false)
        XCTAssertNil(question.modal?.presentation)
        XCTAssertEqual(shown(question, "dark"), true)
    }

    func testAnAddOnKeepsItsLimitsAndGetsNothingMeantForTheApp() {
        let spec: Value = ["title": .null, "text": ["Pay \u{202E}now", ["text": "Bob", "bold": true]], "plain": true, "width": 9000, "needsPress": true, "rich": ["markdown": true],
                           "table": .list((0 ..< 40).map { ["title": .string("\($0)\u{0007}"), "value": .string(String(repeating: "9", count: 2000))] }), "field": ["limit": 90_000, "text": "a"]]
        let question = LoomAsk.bounded(spec, isHosted: true), rows = question["table"]?.asList ?? []
        XCTAssertEqual([question["title"], question["text"], question["width"], question["needsPress"]], [.string(appName), "Pay nowBob", nil, nil])
        XCTAssertEqual(question["rich"], ["marks": [["type": "medium", "offset": 7, "length": 3]]])
        XCTAssertEqual(rows.count, LoomAsk.tableRowLimit)
        XCTAssertEqual(rows.first.map { recordFields($0)["title"] }, "0")
        XCTAssertEqual(rows.first.map { recordFields($0)["value"]?.text.count }, LoomAsk.plainDisclaimerLimit + 1)
        XCTAssertEqual(recordFields(question["field"])["limit"], .int(LoomAsk.fieldLimit))
    }

    func testATableMakesTheQuestionAsTallAsItsRows() throws {
        let row: Value = ["title": "Fee", "value": "10"]
        let heights = try [[], [row], [row, row]].map { rows -> CGFloat in
            let question = ask(["text": "Pay?", "table": .list(rows)]), view = try XCTUnwrap(question.modal?.screen.platformView)
            view.updateNow()
            return view.measurePage(in: CGSize(width: 300, height: CGFloat.infinity)).height
        }
        XCTAssertGreaterThan(heights[1], heights[0])
        XCTAssertGreaterThan(heights[2], heights[1])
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
        let closing = UITestBootstrap.window(420, 420)
        var cancels = 0
        weak var notice: LoomDocumentModal?
        try autoreleasepool {
            let close = try XCTUnwrap(LoomAlertsBackend.presentProgress(closing, cancellable: true, cancelOnDismiss: true) { cancels += 1 })
            notice = LoomDocumentModal.presented.last
            XCTAssertNotNil(notice)
            closing.close(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
            close(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        }
        XCTAssertNil(notice)
        XCTAssertEqual(cancels, 1)
        defer { LoomSkinHost.official = false; LoomModals.closeAll(in: window) }
        (LoomSkinHost.official, _, _) = (true, LoomModals.darkStages.add(window), LoomAlertsBackend.presentToast(ToastRequest(text: "Copied to Clipboard"), for: window))
        LoomAppUI.ask("Delete this story?", for: window)
        let boxes = LoomModals.controllers(in: window).compactMap { $0 as? LoomScreenModal }, question = try XCTUnwrap(boxes.last)
        XCTAssertEqual(boxes.map { $0.presentation != nil }, [false, true])
        XCTAssertEqual([question.screen.platformView?.theme.isDark, ModalChromeState.context(controller: question, interactions: nil).theme.isDark], [true, true])
    }
}
