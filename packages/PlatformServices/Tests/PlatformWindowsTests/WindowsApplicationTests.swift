import Foundation
import PlatformServices
@testable import PlatformWindows
import PlatformTestSupport
import XCTest

final class WindowsApplicationTests: XCTestCase {
    private lazy var host = Host()
    private lazy var center = NotificationCenter()
    private lazy var app = WindowsApplication(host: host, center: center)
    private final class Window: PlatformNamedWindow {
        let name = "chat"
        let watch = DesktopWindowWatch(initial: .init(focused: true, shown: true, scale: 96))
    }
    private final class StatusItem: PlatformStatusItem {
        func remove() {}
    }

    final class Host: StandInApplicationHost, WindowsApplicationHost, DesktopWindowWatchHost {
        var loop: ((Host, WindowsApplication) -> Void)?
        var allowsActivation = true
        var activations: [Bool] = []
        var flashes: [WindowsTaskbarFlash] = []
        var hides = 0
        var badge: String?
        init() {
            super.init(name: "Windows")
            windows = [Window()]
        }
        func run(_ application: WindowsApplication) { loop?(self, application) }
        func activate(force: Bool) -> Bool {
            activations.append(force)
            return allowsActivation
        }
        func flashTaskbar(_ flash: WindowsTaskbarFlash) { flashes.append(flash) }
        override func hide() { hides += 1 }
        func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching? {
            (windows.first { $0 === window } as? Window)?.watch
        }
    }

    private final class Log {
        var events: [PlatformApplicationEvent] = []
        var handlers: [PlatformApplicationEvent: () -> Void] = [:]
        private let center: NotificationCenter
        private var tokens: [NSObjectProtocol] = []

        init(_ app: WindowsApplication, _ center: NotificationCenter) {
            self.center = center
            tokens = PlatformApplicationEvent.allCases.map { event in
                center.addObserver(forName: app.notification(event), object: nil, queue: nil) { [weak self] _ in
                    self?.events.append(event)
                    self?.handlers.removeValue(forKey: event)?()
                }
            }
        }

        deinit { tokens.forEach(center.removeObserver) }
    }

    func testFocusAndHideOrderSurvivesReentrantUpdates() {
        let log = Log(app, center)
        host.loop = { _, app in
            app.update(active: true, hidden: false)
            app.update(active: true, hidden: false)
            log.handlers[.willResignActive] = {
                XCTAssertTrue(app.isActive)
                app.update(active: true, hidden: false)
            }
            app.update(active: true, hidden: true)
            XCTAssertTrue(app.isActive && !app.isHidden)
            log.handlers[.didHide] = { app.update(active: true, hidden: false) }
            app.update(active: false, hidden: true)
            XCTAssertTrue(app.isActive && !app.isHidden)
        }
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .didBecomeActive,
                                    .willResignActive, .didResignActive, .didHide, .didUnhide, .didBecomeActive,
                                    .willResignActive, .didResignActive, .didHide, .didUnhide, .didBecomeActive,
                                    .willTerminate])
    }

    func testTerminateAndClosedSessionPostWillTerminateOnce() {
        for quit in [{ (app: WindowsApplication) in app.terminate() }, { $0.sessionWillEnd() }] {
            let host = Host(), center = NotificationCenter()
            let app = WindowsApplication(host: host, center: center)
            let log = Log(app, center)
            host.loop = { host, app in
                log.handlers[.willTerminate] = {
                    XCTAssertEqual(host.quits, 0)
                    app.terminate()
                    app.sessionWillEnd()
                }
                quit(app)
                XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
                app.terminate()
                app.sessionWillEnd()
                app.update(active: true, hidden: false)
                app.screenParametersChanged()
                app.occlusionChanged()
            }
            app.run()
            app.sessionWillEnd()
            app.run()
            XCTAssertEqual(log.events, [.didFinishLaunching, .willTerminate])
            XCTAssertEqual(host.quits, 1)
            XCTAssertFalse(app.isRunning || app.isActive)
        }
    }

    func testEndOfEventLoopPostsWillTerminateOnce() {
        let log = Log(app, center)
        app.terminate()
        app.sessionWillEnd()
        XCTAssertEqual(log.events, [])
        host.loop = { _, app in
            XCTAssertTrue(app.isRunning)
            app.screenParametersChanged()
            app.occlusionChanged()
        }
        app.run()
        app.terminate()
        app.sessionWillEnd()
        app.run()
        XCTAssertEqual(log.events, [.didFinishLaunching, .didChangeScreenParameters, .didChangeOcclusionState, .willTerminate])
        XCTAssertEqual(host.quits, 0)
    }

    func testRefusedActivationFlashesTaskbar() {
        app.activate(ignoringOtherApps: true)
        app.activateCooperatively()
        XCTAssertEqual(host.flashes, [])
        host.allowsActivation = false
        app.activate(ignoringOtherApps: true)
        app.activateCooperatively()
        XCTAssertEqual(host.activations, [true, false, true, false])
        XCTAssertEqual(host.flashes, [.times(3), .times(3)])
        XCTAssertFalse(app.isActive)
    }

    func testUserAttentionFlashesUntilForegroundOnlyWhenCritical() {
        let first = app.requestUserAttention(.informational)
        let second = app.requestUserAttention(.critical)
        XCTAssertTrue(first != 0 && second != 0 && first != second)
        XCTAssertEqual(host.flashes, [.times(3), .untilForeground])
        host.loop = { _, app in
            app.update(active: true, hidden: false)
            XCTAssertEqual(app.requestUserAttention(.informational), 0)
            XCTAssertEqual(app.requestUserAttention(.critical), 0)
        }
        app.run()
        XCTAssertEqual(host.flashes, [.times(3), .untilForeground])
    }

    func testWindowQueriesAndActionsUseCurrentHost() {
        let window = Window()
        host.windows = [window]
        var changes: [PlatformWindowEvent] = []
        let observation = app.observeWindow(window, [.close]) { changes.append($0) }
        window.watch.update(.init(focused: false, shown: true, scale: 96))
        XCTAssertNil(app.keyWindow)
        window.watch.update(.init(focused: true, shown: true, scale: 96))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(app.windowState(window).isKey)
        XCTAssertTrue(app.windowHit(at: CGPoint(x: 1, y: 2))?.window === window)
        XCTAssertTrue(app.hasWindow(named: "chat") && app.isVisible)
        XCTAssertTrue(app.sendAction(named: "copy:", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "", from: app.keyWindow))
        XCTAssertFalse(app.sendAction(named: "copy:\0", from: app.keyWindow))
        window.watch.close()
        observation.cancel()
        XCTAssertEqual(changes, [.close])
        XCTAssertEqual(app.windowState(window), PlatformWindowState())
        host.windows.removeAll()
        XCTAssertNil(app.keyWindow)
        XCTAssertFalse(app.hasWindow(named: "chat") || app.isVisible)
    }

    func testOnlyCountsReachTheBadge() {
        var counts: [Int32] = []
        let badge = DesktopBadgeDelivery<Int32> { count, done in
            counts.append(count)
            done(true)
        }
        for label in ["99", "100", "100", "0", "12", "012", "1\"/>", "2147483648", "-1", "2147483647", nil] { badge.set(label) }
        XCTAssertEqual(counts, [99, 100, 0, 12, 0, 2147483647, 0])
    }

    func testLateCompletionCannotOverwritePendingClear() {
        var calls: [Int32] = []
        var replies: [(Bool) -> Void] = []
        let badge = DesktopBadgeDelivery<Int32> { count, done in
            calls.append(count)
            replies.append(done)
        }
        badge.set("2")
        badge.set("4")
        badge.set(nil)
        XCTAssertEqual(calls.count, 1)
        replies[0](true)
        replies[0](false)
        badge.flush()
        XCTAssertEqual(calls, [2, 0])
        guard replies.count == 2 else { return XCTFail() }
        replies[1](false)
        XCTAssertEqual(calls.count, 2)
        badge.flush()
        XCTAssertEqual(calls.last, 0)
        guard replies.count == 3 else { return XCTFail() }
        replies[2](true)
        badge.flush()
        XCTAssertEqual(calls.count, 3)
    }

    func testSynchronousFailureDrainsLatestUpdateWithoutNestedCalls() {
        weak var active: DesktopBadgeDelivery<Int32>?
        var sending = false
        var counts: [Int32] = []
        let badge = DesktopBadgeDelivery<Int32> { count, done in
            XCTAssertFalse(sending)
            sending = true
            counts.append(count)
            if counts.count == 1 {
                active?.set("6")
                active?.set("7")
                done(false)
            } else {
                done(true)
            }
            sending = false
        }
        active = badge
        badge.set("5")
        XCTAssertEqual(counts, [5, 7])
    }

    func testDesktopRequestsReachHost() {
        let status = StatusItem()
        app.hide()
        app.setActivationPolicy(.accessory)
        app.dockBadgeLabel = "5"
        XCTAssertEqual(host.badge, "5")
        app.dockBadgeLabel = nil
        host.status = status
        host.isRightToLeft = true
        host.effectiveAppearance = .dark
        host.accentColor = (0, 0.5, 1, 1)
        var appearances = 0
        let observation = app.observeAppearance { appearances += 1 }
        host.appearanceChanged?()
        observation.cancel()
        XCTAssertEqual(host.hides, 1)
        XCTAssertEqual(host.policy, .accessory)
        XCTAssertNil(host.badge)
        XCTAssertNil(app.dockBadgeLabel)
        XCTAssertTrue(app.makeStatusItem() === status)
        XCTAssertTrue(app.isRightToLeft)
        XCTAssertEqual(app.effectiveAppearance, .dark)
        XCTAssertEqual(app.accentColor?.green, 0.5)
        XCTAssertEqual(app.systemColor(.red, appearance: nil), PlatformColor(red: 0, green: 0, blue: 0))
        XCTAssertEqual(app.systemColor(.red, appearance: .light), PlatformColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(appearances, 1)
        XCTAssertNil(host.appearanceChanged)
    }

    func testRelaunchIsIdempotentAndRestartsAfterWatcherExit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("windows-restart-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: root.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: root) }
        app.program = root.path
        var waiting = true
        var launches = 0
        app.start = { _, _ in
            launches += 1
            return { waiting }
        }
        try app.relaunchAfterExit()
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 1)
        waiting = false
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 2)
    }

    func testRelaunchCanRetryAfterStartFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("windows-restart-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: root.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: root) }
        app.program = root.path
        var launches = 0
        app.start = { _, _ in
            launches += 1
            if launches == 1 { throw CocoaError(.fileReadNoPermission) }
            return { true }
        }
        XCTAssertThrowsError(try app.relaunchAfterExit())
        XCTAssertNil(app.restart)
        try app.relaunchAfterExit()
        XCTAssertEqual(launches, 2)
    }

    func testRelaunchRejectsMissingAndDirectoryPathsWithoutStarting() throws {
        var launches = 0
        app.start = { _, _ in
            launches += 1
            return { true }
        }
        for path in [nil, "", FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path] {
            app.program = path
            XCTAssertThrowsError(try app.relaunchAfterExit()) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .executableNotLoadable)
            }
        }
        app.program = FileManager.default.temporaryDirectory.path
        XCTAssertThrowsError(try app.relaunchAfterExit())
        XCTAssertEqual(launches, 0)
    }

    func testRelaunchCommandRoundTripsSpecialProgramPath() throws {
        let path = "C:\\Program Files\\Telegram & 'quote' \"unicode\" \("🦄")"
        let command = WindowsRestart.command(program: path, programArguments: ["--root", "D:\\my data\\"], systemDirectory: "C:\\Windows")
        XCTAssertEqual(command.shell, "C:\\Windows\\WindowsPowerShell\\v1.0\\powershell.exe")
        let encoded = try XCTUnwrap(command.arguments.split(separator: " ").last)
        let scriptData = try XCTUnwrap(Data(base64Encoded: String(encoded)))
        let codeUnits = stride(from: 0, to: scriptData.count, by: 2).map { UInt16(scriptData[$0]) | UInt16(scriptData[$0 + 1]) << 8 }
        let script = String(decoding: codeUnits, as: UTF16.self)
        let prefix = "[Console]::In.ReadToEnd() | Out-Null; Start-Process -FilePath ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"
        XCTAssertTrue(script.hasPrefix(prefix))
        XCTAssertTrue(script.hasSuffix(" -ArgumentList ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(Data(#""--root" "D:\my data\\""#.utf8).base64EncodedString())')))"))
        XCTAssertTrue(script.contains(Data(path.utf8).base64EncodedString()))
    }
}
