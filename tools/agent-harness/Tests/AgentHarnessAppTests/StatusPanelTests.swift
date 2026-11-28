import TGUIKit
import XCTest
@testable import AgentHarnessApp

@MainActor
final class StatusPanelTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
    }

    private func ready() -> HarnessController.PreviewState {
        var state = HarnessController.PreviewState()
        state.phase = .ready
        state.paired = true
        state.hasModelKey = true
        state.provisioned = true
        state.telegramConnected = true
        state.running = true
        state.model = "gpt-6-astra"
        state.requestsToday = 65
        state.installedPlugins = ["a", "b"]
        return state
    }

    private func model(_ state: HarnessController.PreviewState, open: @escaping (Section?, String?) -> Void = { _, _ in }) -> StatusPanelModel {
        return StatusPanelModel.make(HarnessController.preview(state), open: open)
    }

    func testARunningAgentOffersToStopAndKeepsThePanelOpen() {
        let panel = model(ready())
        XCTAssertEqual(panel.shape, [[.stop, .open], [.check, .quit]])
        XCTAssertEqual(panel.detail, "Telegram connected · gpt-6-astra")
        XCTAssertFalse(panel.busy)
        let stop = panel.groups[0][0]
        XCTAssertTrue(stop.enabled)
        XCTAssertTrue(stop.stays, "the panel stays open to show the agent stopping")
        XCTAssertFalse(panel.groups[0][1].stays)
        XCTAssertEqual(panel.groups[1][1].shortcut, "⌘Q")
        XCTAssertEqual(panel.stats.map(\.value), ["65", "2", "0"])
        XCTAssertEqual(panel.stats.map(\.section), [.model, .plugins, .memory])
    }

    func testAStoppingAgentCannotBeStoppedTwice() {
        var state = ready()
        state.stopping = true
        let panel = model(state)
        XCTAssertEqual(panel.shape.first, [.stop, .open])
        XCTAssertFalse(panel.groups[0][0].enabled)
        XCTAssertTrue(panel.busy)
    }

    func testAStoppedAgentOffersToStart() {
        var state = ready()
        state.phase = .stopped
        state.running = false
        let panel = model(state)
        XCTAssertEqual(panel.shape.first, [.start, .open])
        XCTAssertTrue(panel.groups[0][0].stays)
        XCTAssertFalse(panel.busy)
    }

    func testAnUnfinishedSetupLeadsToTheSetupPage() {
        var visited: [Section?] = []
        let panel = model(HarnessController.PreviewState(), open: { section, _ in visited.append(section) })
        XCTAssertEqual(panel.shape.first, [.setup, .open])
        XCTAssertEqual(panel.detail, "Telegram not connected", "no model name before a model is connected")
        panel.groups[0][0].run()
        panel.groups[0][1].run()
        XCTAssertEqual(visited, [.overview, nil])
    }

    func testAProblemComesFirstAndOpensItsPage() {
        var state = ready()
        state.phase = .failed
        state.running = false
        var visited: [Section?] = []
        let panel = model(state, open: { section, _ in visited.append(section) })
        XCTAssertEqual(panel.shape.first?.first, .attention)
        panel.groups[0][0].run()
        XCTAssertEqual(visited, [.overview])
    }

    func testSetupInProgressPulsesAndDoesNotOfferToStop() {
        var state = ready()
        state.phase = .provisioning
        let panel = model(state)
        XCTAssertTrue(panel.busy)
        XCTAssertFalse(panel.shape.joined().contains(.stop), "a setup is not stopped from the menu bar")
    }

    private func command(_ role: StatusPanelCommand.Role, enabled: Bool = true) -> StatusPanelCommand {
        return StatusPanelCommand(role: role, symbol: "power", color: .gray, title: role.rawValue, enabled: enabled, run: {})
    }

    private func sample(_ groups: [[StatusPanelCommand]]) -> StatusPanelModel {
        let stats = [
            StatusPanelStat(caption: "Requests today", value: "1280/2000", section: .model, focus: nil),
            StatusPanelStat(caption: "Plugins", value: "6", section: .plugins, focus: nil),
            StatusPanelStat(caption: "Memories", value: "23", section: .memory, focus: nil)
        ]
        return StatusPanelModel(status: "Running", detail: "Telegram connected", color: .gray, busy: false, stats: stats, groups: groups)
    }

    func testThePanelIsAsTallAsItsRows() {
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 300))
        let short = view.update(sample([[command(.stop), command(.open)], [command(.check), command(.quit)]]), animated: false)
        let same = view.update(sample([[command(.start), command(.open)], [command(.check, enabled: false), command(.quit)]]), animated: false)
        let tall = view.update(sample([[command(.attention), command(.stop), command(.open)], [command(.restart), command(.check), command(.quit)]]), animated: false)
        XCTAssertEqual(same, short)
        XCTAssertEqual(tall, short + 2 * StatusPanelRow.height)
        XCTAssertEqual(view.update(sample([[command(.stop), command(.open)], [command(.check), command(.quit)]]), animated: false), short, "the panel shrinks back when the extra rows go away")
    }

    func testTheKeyboardWalksTheEnabledRowsAndRunsTheChosenOne() {
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 300))
        var ran: [StatusPanelCommand.Role] = []
        var visited: [Section] = []
        view.activate = { ran.append($0.role) }
        view.visit = { visited.append($0.section) }
        _ = view.update(sample([[command(.stop), command(.open)], [command(.check, enabled: false), command(.quit)]]), animated: false)
        XCTAssertFalse(view.fire(), "nothing is chosen until a key moves the focus")
        view.move(1)
        XCTAssertTrue(view.fire())
        view.move(1)
        XCTAssertTrue(view.fire())
        view.move(1)
        XCTAssertTrue(view.fire())
        XCTAssertEqual(ran, [.stop, .open, .quit], "the first press of ↓ lands on the first row and a disabled row is skipped")
        view.move(1)
        XCTAssertTrue(view.fire())
        XCTAssertEqual(visited, [.model], "past the last row the focus wraps to the first tile")
        view.move(-1)
        XCTAssertTrue(view.fire())
        XCTAssertEqual(ran.last, .quit)
    }

    func testUpFromNothingChoosesTheLastRow() {
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 300))
        var ran: [StatusPanelCommand.Role] = []
        view.activate = { ran.append($0.role) }
        _ = view.update(sample([[command(.stop), command(.open)], [command(.check), command(.quit)]]), animated: false)
        view.move(-1)
        XCTAssertTrue(view.fire())
        XCTAssertEqual(ran, [.quit])
    }

    func testTheBrainFollowsTheAgent() {
        var state = ready()
        XCTAssertTrue(model(state).ready)
        XCTAssertFalse(model(state).working)
        state.working = true
        XCTAssertTrue(model(state).working)
        state.stopping = true
        XCTAssertFalse(model(state).ready, "a stopping agent dims the brain")
        XCTAssertFalse(model(state).working)
        state = ready()
        state.phase = .stopped
        state.running = false
        state.working = true
        XCTAssertFalse(model(state).ready)
        XCTAssertFalse(model(state).working)
    }

    func testTheBrainRunsOnlyWhileTheHeaderIsInAWindow() {
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 400))
        _ = view.update(sample([[command(.stop), command(.open)], [command(.check), command(.quit)]]), animated: false)
        XCTAssertNil(view.header.mind, "nothing animates before the panel is shown")
        XCTAssertFalse(view.header.icon.isHidden)
        let host = NSWindow(contentRect: NSMakeRect(0, 0, StatusPanelView.width, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        let root = View(frame: NSMakeRect(0, 0, StatusPanelView.width, 400))
        host.contentView = root
        root.addSubview(view)
        XCTAssertEqual(view.header.mind != nil, SettingsMotion.enabled)
        XCTAssertEqual(view.header.icon.isHidden, view.header.mind != nil, "the corner shows the brain or the icon, never both and never neither")
        if let mind = view.header.mind {
            XCTAssertTrue(view.header.bounds.contains(mind.frame))
        }
        view.removeFromSuperview()
        XCTAssertNil(view.header.mind, "a closed panel leaves no brain running")
        XCTAssertFalse(view.header.icon.isHidden)
    }

    func testAPointerAtTheTopEdgeOfTheScreenIsStillOnTheIcon() {
        let icon = NSMakeRect(1200, 952, 30, 30)
        XCTAssertTrue(StatusPanel.covers(icon, NSMakePoint(1215, 965), top: 982))
        XCTAssertTrue(StatusPanel.covers(icon, NSMakePoint(1215, 982), top: 982), "a pointer thrown against the top of the screen reports the screen's own top edge")
        XCTAssertTrue(StatusPanel.covers(icon, NSMakePoint(1200, 952), top: 982))
        XCTAssertFalse(StatusPanel.covers(icon, NSMakePoint(1215, 951), top: 982))
        XCTAssertFalse(StatusPanel.covers(icon, NSMakePoint(1199, 965), top: 982))
        XCTAssertFalse(StatusPanel.covers(icon, NSMakePoint(1230, 965), top: 982))
        XCTAssertFalse(StatusPanel.covers(icon, NSMakePoint(1215, 1400), top: 982), "a window on a display above the menu bar is not the icon")
    }

    func testASystemSessionOpensThePanelOnlyWhenNothingJustDismissedIt() {
        XCTAssertEqual(StatusBar.begins(open: true, now: 10, dismissedAt: 0, command: false), .ignore)
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 0, command: false), .show)
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 9.95, command: false), .refuse, "the click that closed the panel must not open it again")
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 9.75, command: false), .refuse)
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 9.6, command: false), .show)
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 10.5, command: false), .show)
        XCTAssertEqual(StatusBar.begins(open: false, now: 10, dismissedAt: 0, command: true), .refuse, "a ⌘-press moves the icon, it never opens the panel")
    }

    func testAPressWithNoSystemSessionBehindItFallsBackToTheClassicHandler() {
        XCTAssertTrue(StatusBar.fallsBack(sessions: true, open: false, pressedAt: 100, lastBegan: 0, closedAt: 0))
        XCTAssertFalse(StatusBar.fallsBack(sessions: false, open: false, pressedAt: 100, lastBegan: 0, closedAt: 0))
        XCTAssertFalse(StatusBar.fallsBack(sessions: true, open: true, pressedAt: 100, lastBegan: 0, closedAt: 0))
        XCTAssertFalse(StatusBar.fallsBack(sessions: true, open: false, pressedAt: 100, lastBegan: 99.9, closedAt: 0), "the session began for this press")
        XCTAssertFalse(StatusBar.fallsBack(sessions: true, open: false, pressedAt: 100, lastBegan: 100.1, closedAt: 0))
        XCTAssertFalse(StatusBar.fallsBack(sessions: true, open: false, pressedAt: 100, lastBegan: 0, closedAt: 99.9), "the press closed the panel")
    }

    func testTheFallbackIsJudgedOnlyAfterThePressIsReleased() {
        XCTAssertEqual(StatusBar.waits(held: true, now: 100.1, pressedAt: 100, releasedAt: nil), .again(releasedAt: nil))
        XCTAssertEqual(StatusBar.waits(held: true, now: 103, pressedAt: 100, releasedAt: 102.9), .again(releasedAt: nil), "pressed again: the wait starts over")
        XCTAssertEqual(StatusBar.waits(held: false, now: 103.1, pressedAt: 100, releasedAt: nil), .again(releasedAt: 103.1))
        XCTAssertEqual(StatusBar.waits(held: false, now: 103.2, pressedAt: 100, releasedAt: 103.1), .again(releasedAt: 103.1))
        XCTAssertEqual(StatusBar.waits(held: false, now: 103.1 + StatusBar.sessionWait, pressedAt: 100, releasedAt: 103.1), .decide)
        XCTAssertEqual(StatusBar.waits(held: true, now: 100 + StatusBar.sessionPatience + 1, pressedAt: 100, releasedAt: nil), .giveUp)
    }

    func testClicksThatCloseThePanelInEachMode() {
        XCTAssertTrue(StatusPanel.spares(yields: true, aims: true, onSource: false, timestamp: 50, opened: 10))
        XCTAssertFalse(StatusPanel.spares(yields: true, aims: false, onSource: false, timestamp: 5, opened: 10))
        XCTAssertTrue(StatusPanel.spares(yields: false, aims: true, onSource: false, timestamp: 10, opened: 10), "the click that opened the panel")
        XCTAssertFalse(StatusPanel.spares(yields: false, aims: true, onSource: false, timestamp: 10.01, opened: 10), "a second click on the icon closes")
        XCTAssertTrue(StatusPanel.spares(yields: false, aims: true, onSource: true, timestamp: 10.2, opened: 10), "the opening click forwarded to the status window")
        XCTAssertFalse(StatusPanel.spares(yields: false, aims: true, onSource: true, timestamp: 10.3, opened: 10))
    }

    func testTheSystemSessionSelectorsExistWhereTheSystemHasThem() throws {
        let bar = StatusBar.shared
        XCTAssertTrue(bar.responds(to: NSSelectorFromString("statusItem:didBeginExpandedInterfaceSession:")))
        XCTAssertTrue(bar.responds(to: NSSelectorFromString("statusItemDidEndExpandedInterfaceSession:animated:")))
        guard let adopted = NSProtocolFromString("NSStatusItemExpandedInterfaceDelegate") else {
            throw XCTSkip("this macOS has no expanded-interface sessions")
        }
        XCTAssertTrue(NSStatusItem.instancesRespond(to: StatusBar.delegateSetter))
        XCTAssertTrue(NSStatusItem.instancesRespond(to: StatusBar.sessionGetter))
        let session: AnyClass = try XCTUnwrap(NSClassFromString("NSStatusItemExpandedInterfaceSession"))
        XCTAssertTrue(session.instancesRespond(to: StatusBar.sessionCancel))
        for name in ["statusItem:didBeginExpandedInterfaceSession:", "statusItemDidEndExpandedInterfaceSession:animated:"] {
            let selector = NSSelectorFromString(name)
            let required = protocol_getMethodDescription(adopted, selector, true, true)
            let optional = protocol_getMethodDescription(adopted, selector, false, true)
            let declared = try XCTUnwrap(required.types ?? optional.types, name)
            let method = try XCTUnwrap(class_getInstanceMethod(StatusBar.self, selector), name)
            let ours = try XCTUnwrap(method_getTypeEncoding(method), name)
            let strip: (UnsafePointer<CChar>) -> String = { String(cString: $0).filter { !$0.isNumber } }
            XCTAssertEqual(strip(ours), strip(declared), name)
        }
    }

    func testAPressOnTheIconThatAlreadyClosedThePanelDoesNotOpenItAgain() {
        XCTAssertTrue(StatusBar.dismisses(open: true, pressedAt: 20, closedAt: 0))
        XCTAssertTrue(StatusBar.dismisses(open: false, pressedAt: 20.017, closedAt: 20), "the click reached the outside-click watcher first")
        XCTAssertTrue(StatusBar.dismisses(open: false, pressedAt: 19.99, closedAt: 20))
        XCTAssertFalse(StatusBar.dismisses(open: false, pressedAt: 20.6, closedAt: 20))
        XCTAssertFalse(StatusBar.dismisses(open: false, pressedAt: 18, closedAt: 20), "a click that waited in the queue behind a stalled close still opens the panel")
        XCTAssertFalse(StatusBar.dismisses(open: false, pressedAt: 20, closedAt: 0))
    }

    func testASecondPressRightAfterStartDoesNotStopTheAgentAgain() {
        let panel = StatusPanel()
        var ran: [StatusPanelCommand.Role] = []
        let start = StatusPanelCommand(role: .start, symbol: "play.fill", color: .gray, title: "Start Agent", stays: true, run: { ran.append(.start) })
        let stop = StatusPanelCommand(role: .stop, symbol: "stop.fill", color: .gray, title: "Stop Agent", stays: true, run: { ran.append(.stop) })
        panel.run(start)
        panel.run(stop)
        XCTAssertEqual(ran, [.start], "the row turns into Stop under the pointer; the second half of a double click must not press it")
        let open = StatusPanelCommand(role: .open, symbol: "macwindow", color: .gray, title: "Open Dictator", run: { ran.append(.open) })
        panel.run(open)
        XCTAssertEqual(ran, [.start, .open])
    }

    func testReleasingAPressOverARowRunsIt() {
        let host = NSWindow(contentRect: NSMakeRect(0, 0, StatusPanelView.width, 400), styleMask: [.borderless], backing: .buffered, defer: true)
        let view = StatusPanelView(frame: NSMakeRect(0, 0, StatusPanelView.width, 400))
        var ran: [StatusPanelCommand.Role] = []
        var visited: [Section] = []
        view.activate = { ran.append($0.role) }
        view.visit = { visited.append($0.section) }
        let height = view.update(sample([[command(.stop), command(.open)], [command(.check, enabled: false), command(.quit)]]), animated: false)
        let root = View(frame: NSMakeRect(0, 0, StatusPanelView.width, 400))
        host.contentView = root
        view.frame = NSMakeRect(0, 0, StatusPanelView.width, height)
        root.addSubview(view)
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            return view.convert(NSMakePoint(x, y), to: nil)
        }
        let first = StatusPanelHeader.height + StatusPanelTile.height + 10 + 4
        XCTAssertTrue(view.release(at: point(160, first + StatusPanelRow.height * 0.5)))
        XCTAssertTrue(view.release(at: point(160, first + StatusPanelRow.height * 1.5)))
        XCTAssertEqual(ran, [.stop, .open])
        XCTAssertTrue(view.release(at: point(40, StatusPanelHeader.height + 20)))
        XCTAssertEqual(visited, [.model])
        XCTAssertFalse(view.release(at: point(160, 30)), "the header is not a button")
        let second = first + StatusPanelRow.height * 2 + 4 + 8 + 4
        XCTAssertFalse(view.release(at: point(160, second + StatusPanelRow.height * 0.5)), "a disabled row does nothing")
        XCTAssertTrue(view.release(at: point(160, second + StatusPanelRow.height * 1.5)))
        XCTAssertEqual(ran, [.stop, .open, .quit])
    }
}
