import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public protocol WindowsWindowWatchHost: WindowsApplicationHost {
    func windowWatch(for window: AnyObject) -> WindowsWindowWatch?
}

public extension WindowsWindowWatchHost {
    func windowState(_ window: AnyObject) -> PlatformWindowState {
        windowWatch(for: window)?.state ?? PlatformWindowState()
    }

    func observeWindow(_ window: AnyObject, events: [PlatformWindowEvent], handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        windowWatch(for: window)?.observe(events, handler) ?? PlatformBlockObservation {}
    }
}

public struct WindowsWindowSnapshot: DesktopWindowSnapshot {
    public let state: PlatformWindowState
    public let scale: Double

    init(foreground: Bool, shown: Bool, minimized: Bool = false, occluded: Bool = false, dpi: UInt32 = 96) {
        state = PlatformWindowState(isKey: foreground && shown && !minimized,
                                    isVisible: shown && !minimized && !occluded,
                                    isMinimized: minimized, isOrderedIn: shown)
        scale = Double(dpi) / 96
    }
}

public final class WindowsWindowWatch: DesktopWindowWatch<WindowsWindowSnapshot> {
    typealias Snapshot = WindowsWindowSnapshot
}

#if os(Windows)
extension WindowsWindowWatch {
    private static let lock = NSLock()
    private static var nextWatchID: UINT_PTR = 0
    private static var watches: [UINT_PTR: () -> WindowsWindowWatch?] = [:]

    public convenience init?(window: HWND) {
        let owner = GetWindowThreadProcessId(window, nil)
        guard owner == GetCurrentThreadId() else { return nil }
        self.init(Snapshot(window))
        let id = Self.lock.withLock {
            Self.nextWatchID += 1
            Self.watches[Self.nextWatchID] = { [weak self] in self }
            return Self.nextWatchID
        }
        guard SetWindowSubclass(window, Self.procedure, id, 0) else {
            Self.lock.withLock { Self.watches[id] = nil }
            return nil
        }
        attach(PlatformBlockObservation {
            Self.lock.withLock { Self.watches[id] = nil }
            if owner == GetCurrentThreadId() {
                Self.detach(window, id)
            } else {
                PostMessageW(window, UINT(WM_NULL), 0, 0)
            }
        })
    }

    private static func detach(_ window: HWND?, _ id: UINT_PTR) {
        RemoveWindowSubclass(window, procedure, id)
    }

    private static let procedure: SUBCLASSPROC = { window, message, wParam, lParam, id, _ in
        let code = Int32(bitPattern: message)
        if code == WM_NULL && lock.withLock({ watches[id] == nil }) {
            detach(window, id)
        } else if code == WM_NCDESTROY {
            lock.withLock { watches[id]?() }?.close()
        }
        let result = DefSubclassProc(window, message, wParam, lParam)
        switch code {
        case WM_ACTIVATE, WM_SETFOCUS, WM_KILLFOCUS, WM_SIZE, WM_WINDOWPOSCHANGED, WM_SHOWWINDOW,
             WM_DISPLAYCHANGE, WM_DPICHANGED, WM_DWMCOMPOSITIONCHANGED, WM_PAINT:
            if let window, let watch = lock.withLock({ watches[id]?() }) {
                let deactivated = code == WM_ACTIVATE && wParam & 0xffff == WPARAM(WA_INACTIVE)
                watch.update(Snapshot(window, deactivated: deactivated))
            }
        default:
            break
        }
        return result
    }
}

private extension WindowsWindowSnapshot {
    init(_ window: HWND, deactivated: Bool = false) {
        let shown = IsWindowVisible(window)
        let minimized = IsIconic(window)
        self.init(foreground: !deactivated && GetForegroundWindow() == window, shown: shown, minimized: minimized,
                  occluded: shown && !minimized && Self.isOccluded(window), dpi: GetDpiForWindow(window))
    }

    private static func isOccluded(_ window: HWND) -> Bool {
        guard MonitorFromWindow(window, DWORD(MONITOR_DEFAULTTONULL)) != nil else { return true }
        var cloaked: DWORD = 0
        DwmGetWindowAttribute(window, DWORD(DWMWA_CLOAKED.rawValue), &cloaked, DWORD(MemoryLayout<DWORD>.size))
        if cloaked != 0 { return true }
        guard let dc = GetDCEx(window, nil, DWORD(DCX_WINDOW | DCX_CACHE | DCX_CLIPSIBLINGS)) else { return false }
        defer { ReleaseDC(window, dc) }
        var clip = RECT()
        return GetClipBox(dc, &clip) == NULLREGION
    }
}
#endif
