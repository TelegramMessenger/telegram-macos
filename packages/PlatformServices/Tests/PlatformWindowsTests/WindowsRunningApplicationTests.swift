import PlatformServices
import PlatformWindows
import XCTest

final class WindowsRunningApplicationTests: XCTestCase {
    private let shell = FakeProcessShell()
    private let files = FakeShellBus()
    private let base = NamedBaseWorkspace()
    private lazy var workspace = WindowsWorkspace(shell: files, base: base, processShell: shell)

    func testShellLookupIgnoresTheHeadlessBase() throws {
        shell.add(pid: 42, name: "Chat", appID: "Telegram.Chat", start: 7)
        shell.windowsByPID[42] = [shell.window(handle: 9, pid: 42, name: "Chat", appID: "Telegram.Chat")]
        shell.foreground = shell.windowsByPID[42]?[0]
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        XCTAssertEqual(app.localizedName, "Chat")
        XCTAssertEqual(app.bundleIdentifier, "Telegram.Chat")
        XCTAssertTrue(app.isCurrent)
        XCTAssertFalse(app.isTerminated)
        XCTAssertEqual(workspace.frontmostApplication?.localizedName, "Chat")
        XCTAssertEqual(base.lookups, 0)
    }

    func testMissingInvalidAndInaccessibleProcessesStayMissing() {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.inaccessible.insert(8)
        for pid: Int32 in [-4, 0, 8, 15] {
            XCTAssertNil(workspace.runningApplication(processIdentifier: pid))
        }
        shell.foreground = shell.window(handle: 3, pid: 15)
        XCTAssertNil(workspace.frontmostApplication)
        shell.foreground = nil
        XCTAssertNil(workspace.frontmostApplication)
        XCTAssertEqual(base.lookups, 0)
    }

    func testWorkspaceWithoutAProcessShellUsesTheBase() {
        let plain = WindowsWorkspace(shell: files, base: base)
        XCTAssertEqual(plain.runningApplication(processIdentifier: 42)?.localizedName, "base")
        XCTAssertEqual(plain.frontmostApplication?.localizedName, "base")
        XCTAssertEqual(base.lookups, 2)
    }

    func testPackagedAppsSharingAFrameHostKeepTheirOwnIdentity() throws {
        shell.current = 1
        shell.add(pid: 100, name: "Application Frame Host", start: 3)
        shell.windowsByPID[100] = [
            shell.window(handle: 11, pid: 100, name: "Mail", appID: "Contoso.Mail"),
            shell.window(handle: 12, pid: 100, name: "Photos", appID: "Contoso.Photos"),
        ]
        shell.foreground = shell.windowsByPID[100]?[1]
        let front = try XCTUnwrap(workspace.frontmostApplication)
        XCTAssertEqual(front.bundleIdentifier, "Contoso.Photos")
        XCTAssertEqual(front.localizedName, "Photos")
        XCTAssertFalse(front.isCurrent)
        XCTAssertEqual(workspace.runningApplication(processIdentifier: 100)?.bundleIdentifier, nil)
    }

    func testReusedPIDDoesNotReplaceApplicationMetadata() throws {
        shell.add(pid: 100, name: "Mail", appID: "Contoso.Mail", start: 7)
        let mail = try XCTUnwrap(workspace.runningApplication(processIdentifier: 100))
        shell.current = 100
        XCTAssertTrue(mail.isCurrent)
        shell.add(pid: 100, name: "Mail Renamed", appID: "Contoso.Mail", start: 7)
        XCTAssertEqual(mail.localizedName, "Mail Renamed")
        shell.add(pid: 100, name: "Photos", appID: "Contoso.Photos", start: 8)
        XCTAssertTrue(mail.isTerminated)
        XCTAssertNil(mail.localizedName)
        XCTAssertNil(mail.bundleIdentifier)
        let photos = try XCTUnwrap(workspace.runningApplication(processIdentifier: 100))
        XCTAssertEqual(photos.localizedName, "Photos")
        XCTAssertEqual(photos.bundleIdentifier, "Contoso.Photos")
    }

    func testTerminationRefreshesAfterTheProcessRestarts() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.foreground = shell.window(handle: 9, pid: 42)
        let app = try XCTUnwrap(workspace.frontmostApplication)
        shell.add(pid: 42, name: "Chat", start: 8)
        XCTAssertTrue(app.isTerminated)
        XCTAssertFalse(app.canActivate)
        app.activate()
        XCTAssertEqual(shell.focused, [])
        XCTAssertFalse(try XCTUnwrap(workspace.runningApplication(processIdentifier: 42)).isTerminated)
    }

    func testActivationSkipsWindowsThatCannotTakeFocus() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.windowsByPID[42] = [
            shell.window(handle: 1, pid: 42, enabled: false),
            shell.window(handle: 2, pid: 42, visible: false),
            shell.window(handle: 3, pid: 42, cloaked: true),
            shell.window(handle: 4, pid: 42, tool: true),
            shell.window(handle: 5, pid: 42, topLevel: false),
            shell.window(handle: 6, pid: 42),
        ]
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        XCTAssertTrue(app.canActivate)
        app.activate()
        XCTAssertEqual(shell.focused, [6])
        XCTAssertEqual(shell.restored, [])
    }

    func testActivationPrefersAVisibleWindowThenTheLastActiveOne() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.windowsByPID[42] = [
            shell.window(handle: 1, pid: 42, minimized: true, lastActive: true),
            shell.window(handle: 2, pid: 42),
            shell.window(handle: 3, pid: 42, lastActive: true),
            shell.window(handle: 4, pid: 42, lastActive: true),
        ]
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        app.activate()
        XCTAssertEqual(shell.focused, [3])
        XCTAssertEqual(shell.restored, [])
    }

    func testMinimizedTargetIsRestoredBeforeFocus() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.windowsByPID[42] = [shell.window(handle: 4, pid: 42, minimized: true)]
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        app.activate()
        XCTAssertEqual(shell.restored, [4])
        XCTAssertEqual(shell.focused, [4])
    }

    func testDeniedFocusDoesNotTryAnotherWindow() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.windowsByPID[42] = [
            shell.window(handle: 2, pid: 42, lastActive: true),
            shell.window(handle: 3, pid: 42),
        ]
        shell.focusResult = false
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        app.activate()
        XCTAssertEqual(shell.focused, [2])
    }

    func testFailedRestoreDoesNotRequestFocus() throws {
        shell.add(pid: 42, name: "Chat", start: 7)
        shell.windowsByPID[42] = [shell.window(handle: 4, pid: 42, minimized: true)]
        shell.restoreResult = false
        let app = try XCTUnwrap(workspace.runningApplication(processIdentifier: 42))
        app.activate()
        XCTAssertEqual(shell.restored, [4])
        XCTAssertEqual(shell.focused, [])
    }
}

private final class NamedBaseWorkspace: FakeBaseWorkspace {
    var lookups = 0
    private let app = NamedApplication()

    override func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        lookups += 1
        return app
    }

    override var frontmostApplication: PlatformRunningApplication? {
        lookups += 1
        return app
    }
}

private final class NamedApplication: PlatformRunningApplication {
    var localizedName: String? { "base" }
    var bundleIdentifier: String? { "base" }
    var canActivate: Bool { false }
    var isTerminated: Bool { false }
    var isCurrent: Bool { false }
    func activate() {}
}

private final class FakeProcessShell: WindowsProcessShell {
    var current: Int32 = 42
    var processes: [Int32: WindowsProcessRecord] = [:]
    var windowsByPID: [Int32: [WindowsWindowRecord]] = [:]
    var inaccessible: Set<Int32> = []
    var foreground: WindowsWindowRecord?
    var focused: [UInt] = []
    var restored: [UInt] = []
    var focusResult = true
    var restoreResult = true

    var currentProcessIdentifier: Int32 { current }

    func add(pid: Int32, name: String, appID: String? = nil, start: UInt64) {
        processes[pid] = WindowsProcessRecord(startTime: start, displayName: name, appUserModelID: appID)
        if windowsByPID[pid] == nil {
            windowsByPID[pid] = [window(handle: UInt(pid), pid: pid, name: name, appID: appID)]
        }
    }

    func window(
        handle: UInt,
        pid: Int32,
        name: String? = nil,
        appID: String? = nil,
        enabled: Bool = true,
        visible: Bool = true,
        cloaked: Bool = false,
        tool: Bool = false,
        topLevel: Bool = true,
        minimized: Bool = false,
        lastActive: Bool = false
    ) -> WindowsWindowRecord {
        WindowsWindowRecord(
            handle: handle,
            processIdentifier: pid,
            appUserModelID: appID,
            displayName: name,
            isEnabled: enabled,
            isVisible: visible,
            isCloaked: cloaked,
            isToolWindow: tool,
            isTopLevel: topLevel,
            isMinimized: minimized,
            isLastActive: lastActive
        )
    }

    func process(_ processIdentifier: Int32) -> WindowsProcessRecord? {
        guard processIdentifier > 0, !inaccessible.contains(processIdentifier) else { return nil }
        return processes[processIdentifier]
    }

    func foregroundWindow() -> WindowsWindowRecord? { foreground }

    func windows(of processIdentifier: Int32) -> [WindowsWindowRecord] {
        windowsByPID[processIdentifier] ?? []
    }

    func restore(_ handle: UInt) -> Bool {
        restored.append(handle)
        return restoreResult
    }

    func focus(_ handle: UInt) -> Bool {
        focused.append(handle)
        return focusResult
    }
}
