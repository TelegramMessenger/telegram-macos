import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import Dispatch
import WinSDK
#endif

final class WindowsWindowWatchTests: XCTestCase {
    private typealias Snapshot = WindowsWindowWatch.Snapshot

    func testInitialStateAndRestoringBehindAnotherApplication() {
        let focused = Snapshot(foreground: true, shown: true)
        let watch = WindowsWindowWatch(focused)
        var events: [PlatformWindowEvent] = []
        var states: [PlatformWindowState] = []
        let token = watch.observe(PlatformWindowEvent.allCases) { [weak watch] event in
            events.append(event)
            if let watch { states.append(watch.state) }
        }
        defer { token.cancel() }
        XCTAssertEqual(watch.state, PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true))
        watch.update(focused)
        XCTAssertTrue(events.isEmpty)

        watch.update(Snapshot(foreground: true, shown: true, minimized: true))
        watch.update(Snapshot(foreground: false, shown: true, minimized: true))
        XCTAssertEqual(watch.state, PlatformWindowState(isMinimized: true, isOrderedIn: true))
        XCTAssertEqual(events, [.focus, .minimization, .occlusion])
        XCTAssertTrue(states.allSatisfy { $0 == watch.state })

        watch.update(Snapshot(foreground: false, shown: true))
        XCTAssertEqual(watch.state, PlatformWindowState(isVisible: true, isOrderedIn: true))
        XCTAssertEqual(events.suffix(2), [.minimization, .occlusion])
        watch.update(focused)
        XCTAssertEqual(events, [.focus, .minimization, .occlusion, .minimization, .occlusion, .focus])
    }

    func testOcclusionIsIndependentOfOrderingAndScale() {
        let watch = WindowsWindowWatch(Snapshot(foreground: false, shown: true))
        var events: [PlatformWindowEvent] = []
        let token = watch.observe([.occlusion, .scale]) { events.append($0) }
        defer { token.cancel() }
        watch.update(Snapshot(foreground: false, shown: true, occluded: true))
        XCTAssertFalse(watch.state.isVisible)
        XCTAssertTrue(watch.state.isOrderedIn)
        watch.update(Snapshot(foreground: false, shown: true, occluded: true, dpi: 144))
        watch.update(Snapshot(foreground: false, shown: true, occluded: true, dpi: 144))
        watch.update(Snapshot(foreground: true, shown: true, dpi: 144))
        watch.update(Snapshot(foreground: true, shown: false, dpi: 144))
        XCTAssertEqual(watch.state, PlatformWindowState())
        XCTAssertEqual(events, [.occlusion, .scale, .occlusion, .occlusion])
    }

    func testFocusSwitchDetachAndTokenReleaseArePerWindow() {
        let front = Snapshot(foreground: true, shown: true)
        let back = Snapshot(foreground: false, shown: true)
        let first = WindowsWindowWatch(front)
        let second = WindowsWindowWatch(back)
        var events: [String] = []
        let a = first.observe([.focus]) { _ in events.append("first") }
        var b: PlatformObservation? = second.observe([.focus]) { _ in events.append("second") }
        first.update(back)
        second.update(front)
        XCTAssertEqual(events, ["first", "second"])
        XCTAssertFalse(first.state.isKey)
        XCTAssertTrue(second.state.isKey)
        a.cancel()
        a.cancel()
        second.update(back)
        first.update(front)
        XCTAssertNotNil(b)
        b = nil
        second.update(front)
        XCTAssertEqual(events, ["first", "second", "second"])
    }

    func testCloseInsideCallbackIsTerminalAndReleasesHandlers() {
        final class Owner {
            var token: PlatformObservation?
        }
        let watch = WindowsWindowWatch(Snapshot(foreground: false, shown: true))
        var events: [PlatformWindowEvent] = []
        var delivering = false
        weak var retained: Owner?
        do {
            let owner = Owner()
            retained = owner
            owner.token = watch.observe(PlatformWindowEvent.allCases) { [weak watch, owner] event in
                XCTAssertFalse(delivering)
                delivering = true
                XCTAssertNotNil(owner)
                events.append(event)
                watch?.close()
                delivering = false
            }
        }
        XCTAssertNotNil(retained)
        watch.update(Snapshot(foreground: true, shown: true, dpi: 144))
        watch.update(Snapshot(foreground: false, shown: true))
        watch.close()
        XCTAssertEqual(events, [.focus, .close])
        XCTAssertEqual(watch.state, PlatformWindowState())
        XCTAssertNil(retained)
    }

    func testCancellingAnotherObserverWhileNotifyingSkipsItAndLaterEvents() {
        let watch = WindowsWindowWatch(Snapshot(foreground: false, shown: true))
        var events: [PlatformWindowEvent] = []
        var other: PlatformObservation?
        let first = watch.observe([.focus]) { _ in other?.cancel() }
        defer { first.cancel() }
        other = watch.observe(PlatformWindowEvent.allCases) { events.append($0) }
        watch.update(Snapshot(foreground: true, shown: true, dpi: 120))
        watch.close()
        XCTAssertTrue(events.isEmpty)
    }

    #if os(Windows)
    private func makeWindow(_ surface: Int32 = 0) throws -> HWND {
        let name = Array("STATIC".utf16) + [0]
        return try XCTUnwrap(CreateWindowExW(DWORD(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | surface), name, nil,
                                           WS_POPUP | DWORD(WS_MINIMIZEBOX), -32000, -32000, 50, 50,
                                           nil, nil, nil, nil))
    }

    func testNativeWindowReportsOnlyChangesOfItsEnabledState() throws {
        let window = try makeWindow()
        defer { if IsWindow(window) { DestroyWindow(window) } }
        let watch = try XCTUnwrap(WindowsWindowWatch(window: window))
        XCTAssertFalse(watch.setEnabled(true))
        XCTAssertTrue(watch.setEnabled(false))
        XCTAssertFalse(IsWindowEnabled(window))
        XCTAssertFalse(watch.setEnabled(false))
        XCTAssertTrue(watch.setEnabled(true))
        XCTAssertTrue(IsWindowEnabled(window))
        DestroyWindow(window)
        XCTAssertFalse(watch.setEnabled(false))
    }

    func testNativeFrameActivationResamplesTheWindow() throws {
        let window = try makeWindow()
        defer { DestroyWindow(window) }
        let watch = try XCTUnwrap(WindowsWindowWatch(window: window))
        SetWindowLongPtrW(window, GWL_STYLE, GetWindowLongPtrW(window, GWL_STYLE) | LONG_PTR(WS_VISIBLE))
        XCTAssertFalse(watch.state.isOrderedIn)
        SendMessageW(window, UINT(WM_NCACTIVATE), 1, 0)
        XCTAssertTrue(watch.state.isOrderedIn)
        XCTAssertFalse(watch.state.isKey)
    }

    func testNativeWindowMinimizesRestoresAndClosesWithoutActivation() throws {
        let window = try makeWindow()
        defer { if IsWindow(window) { DestroyWindow(window) } }
        let watch = try XCTUnwrap(WindowsWindowWatch(window: window))
        XCTAssertEqual(watch.state, PlatformWindowState())
        var events: [PlatformWindowEvent] = []
        let token = watch.observe([.focus, .minimization, .close]) { events.append($0) }
        defer { token.cancel() }
        ShowWindow(window, SW_SHOWNOACTIVATE)
        XCTAssertTrue(watch.state.isOrderedIn)
        ShowWindow(window, SW_SHOWMINNOACTIVE)
        XCTAssertTrue(watch.state.isMinimized)
        ShowWindow(window, SW_SHOWNOACTIVATE)
        XCTAssertFalse(watch.state.isMinimized)
        XCTAssertFalse(watch.state.isKey)
        XCTAssertTrue(DestroyWindow(window))
        XCTAssertEqual(watch.state, PlatformWindowState())
        XCTAssertEqual(events, [.minimization, .minimization, .close])
        XCTAssertNil(WindowsWindowWatch(window: window))
    }

    func testClosingNativeWindowDuringNotificationDoesNotReenterHandler() throws {
        let window = try makeWindow()
        defer { if IsWindow(window) { DestroyWindow(window) } }
        let watch = try XCTUnwrap(WindowsWindowWatch(window: window))
        var events: [PlatformWindowEvent] = []
        var destroying = false
        let token = watch.observe([.minimization, .close]) { event in
            XCTAssertFalse(destroying)
            events.append(event)
            if event == .minimization {
                destroying = true
                XCTAssertTrue(DestroyWindow(window))
                destroying = false
            }
        }
        defer { token.cancel() }
        ShowWindow(window, SW_SHOWMINNOACTIVE)
        XCTAssertEqual(events, [.minimization, .close])
        XCTAssertFalse(IsWindow(window))
    }

    func testReleasingNativeWatchLeavesNoCallbackOnTheLiveWindow() throws {
        let window = try makeWindow()
        defer { DestroyWindow(window) }
        weak var released: WindowsWindowWatch?
        let token: PlatformObservation
        do {
            let watch = try XCTUnwrap(WindowsWindowWatch(window: window))
            released = watch
            token = watch.observe(PlatformWindowEvent.allCases) { _ in XCTFail("Stale callback") }
        }
        XCTAssertNil(released)
        ShowWindow(window, SW_SHOWMINNOACTIVE)
        token.cancel()
    }

    func testReleasingWatchOnWorkerPostsDetachToWindowThread() throws {
        final class Owner {
            var watch: WindowsWindowWatch?
        }
        let window = try makeWindow()
        defer { DestroyWindow(window) }
        let owner = Owner()
        owner.watch = try XCTUnwrap(WindowsWindowWatch(window: window))
        weak var released: WindowsWindowWatch?
        released = owner.watch
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async(execute: DispatchWorkItem {
            owner.watch = nil
            done.signal()
        })
        guard done.wait(timeout: .now() + 2) == .success else { return XCTFail("Release blocked") }
        XCTAssertNil(released)
        var message = MSG()
        XCTAssertTrue(PeekMessageW(&message, window, 0, 0, UINT(PM_REMOVE | (QS_POSTMESSAGE << 16))))
        XCTAssertEqual(message.message, UINT(WM_NULL))
        DispatchMessageW(&message)
        XCTAssertTrue(IsWindow(window))
    }

    func testNativeInitialStateAndIndependentWindows() throws {
        let first = try makeWindow()
        defer { DestroyWindow(first) }
        let second = try makeWindow()
        defer { DestroyWindow(second) }
        ShowWindow(first, SW_SHOWMINNOACTIVE)
        let a = try XCTUnwrap(WindowsWindowWatch(window: first))
        let b = try XCTUnwrap(WindowsWindowWatch(window: second))
        XCTAssertEqual(a.state, PlatformWindowState(isMinimized: true, isOrderedIn: true))
        XCTAssertEqual(b.state, PlatformWindowState())
        var changes: [String] = []
        let x = a.observe([.minimization]) { _ in changes.append("first") }
        let y = b.observe([.minimization]) { _ in changes.append("second") }
        defer { x.cancel(); y.cancel() }
        ShowWindow(first, SW_SHOWNOACTIVATE)
        ShowWindow(first, SW_SHOWNOACTIVATE)
        XCTAssertEqual(changes, ["first"])
        ShowWindow(second, SW_SHOWMINNOACTIVE)
        XCTAssertEqual(changes, ["first", "second"])
        XCTAssertFalse(a.state.isMinimized)
        XCTAssertTrue(b.state.isMinimized)
    }

    private func withWindowPair(_ run: (HWND, HWND, UINT) throws -> Void) throws {
        let original = try XCTUnwrap(GetThreadDesktop(GetCurrentThreadId()))
        let name = Array(UUID().uuidString.utf16) + [0]
        let access = DWORD(DESKTOP_CREATEWINDOW | DESKTOP_READOBJECTS | DESKTOP_WRITEOBJECTS)
        guard let desktop = CreateDesktopW(name, nil, nil, 0, access, nil) else {
            throw XCTSkip("No private test desktop available")
        }
        defer { XCTAssertTrue(CloseDesktop(desktop)) }
        guard SetThreadDesktop(desktop) else { throw XCTSkip("Test thread already owns windows") }
        defer { XCTAssertTrue(SetThreadDesktop(original)) }
        for surface in [0, WS_EX_NOREDIRECTIONBITMAP] {
            let lower = try makeWindow(surface)
            defer { DestroyWindow(lower) }
            let cover = try makeWindow()
            defer { if IsWindow(cover) { DestroyWindow(cover) } }
            let flags = UINT(SWP_NOACTIVATE | SWP_SHOWWINDOW)
            XCTAssertTrue(SetWindowPos(lower, nil, 10, 10, 80, 80, flags))
            try run(lower, cover, flags)
        }
    }

    func testCoveringAndUncoveringWithAnotherWindow() throws {
        try withWindowPair { first, second, flags in
            let a = try XCTUnwrap(WindowsWindowWatch(window: first))
            let b = try XCTUnwrap(WindowsWindowWatch(window: second))
            XCTAssertTrue(a.state.isVisible)
            var changes: [Bool] = []
            let token = a.observe([.occlusion]) { [weak a] _ in changes.append(a?.state.isVisible == true) }
            defer { token.cancel() }
            XCTAssertTrue(SetWindowPos(second, nil, 11, 10, 80, 80, flags))
            XCTAssertTrue(a.state.isVisible)
            XCTAssertTrue(SetWindowPos(second, nil, 10, 10, 80, 80, flags))
            XCTAssertTrue(b.state.isVisible)
            XCTAssertFalse(a.state.isVisible)
            XCTAssertTrue(a.state.isOrderedIn)
            XCTAssertFalse(try XCTUnwrap(WindowsWindowWatch(window: first)).state.isVisible)
            ShowWindow(second, SW_HIDE)
            XCTAssertTrue(a.state.isVisible)
            ShowWindow(second, SW_SHOWNOACTIVATE)
            XCTAssertFalse(a.state.isVisible)
            XCTAssertTrue(DestroyWindow(second))
            XCTAssertEqual(b.state, PlatformWindowState())
            XCTAssertTrue(a.state.isVisible)
            XCTAssertEqual(changes, [false, true, false, true])
        }
    }

    func testUnwatchedCoverCannotLeaveTheWindowHiddenAfterFocusLoss() throws {
        try withWindowPair { lower, cover, flags in
            let watch = try XCTUnwrap(WindowsWindowWatch(window: lower))
            XCTAssertTrue(watch.state.isVisible)
            XCTAssertTrue(SetWindowPos(cover, nil, 10, 10, 80, 80, flags))
            SendMessageW(lower, UINT(WM_KILLFOCUS), 0, 0)
            ShowWindow(cover, SW_HIDE)
            XCTAssertFalse(IsWindowVisible(cover))
            XCTAssertTrue(watch.state.isVisible)
        }
    }

    func testCoverCountsFromFirstWatchUntilLastWatchIsReleased() throws {
        try withWindowPair { lower, cover, flags in
            XCTAssertTrue(SetWindowPos(cover, nil, 10, 10, 80, 80, flags))
            let watch = try XCTUnwrap(WindowsWindowWatch(window: lower))
            XCTAssertTrue(watch.state.isVisible)
            var changes: [Bool] = []
            let token = watch.observe([.occlusion]) { [weak watch] _ in changes.append(watch?.state.isVisible == true) }
            defer { token.cancel() }
            var a = WindowsWindowWatch(window: cover)
            var b = WindowsWindowWatch(window: cover)
            XCTAssertNotNil(a)
            XCTAssertNotNil(b)
            XCTAssertFalse(watch.state.isVisible)
            a = nil
            XCTAssertFalse(watch.state.isVisible)
            b = nil
            XCTAssertTrue(watch.state.isVisible)
            XCTAssertEqual(changes, [false, true])
        }
    }

    func testMultipleOpaqueWindowsCanCoverAnEntireWindow() throws {
        try withWindowPair { first, right, flags in
            let left = try makeWindow()
            defer { DestroyWindow(left) }
            XCTAssertTrue(SetWindowPos(left, nil, 10, 10, 40, 80, flags))
            let watch = try XCTUnwrap(WindowsWindowWatch(window: first))
            let leftWatch = try XCTUnwrap(WindowsWindowWatch(window: left))
            let peer = try XCTUnwrap(WindowsWindowWatch(window: right))
            XCTAssertTrue(watch.state.isVisible)
            let style = GetWindowLongW(right, GWL_EXSTYLE)
            SetWindowLongW(right, GWL_EXSTYLE, style | WS_EX_LAYERED)
            XCTAssertTrue(SetLayeredWindowAttributes(right, 0, 100, DWORD(LWA_ALPHA)))
            XCTAssertTrue(SetWindowPos(right, nil, 50, 10, 40, 80, flags))
            XCTAssertTrue(watch.state.isVisible)
            SetWindowLongW(right, GWL_EXSTYLE, style)
            XCTAssertTrue(SetWindowPos(right, nil, 50, 10, 40, 80, flags | UINT(SWP_FRAMECHANGED)))
            XCTAssertFalse(watch.state.isVisible)
            ShowWindow(right, SW_SHOWMINNOACTIVE)
            XCTAssertTrue(peer.state.isMinimized)
            XCTAssertTrue(leftWatch.state.isVisible)
            XCTAssertTrue(watch.state.isVisible)
        }
    }
    #endif
}
