import Foundation
import PlatformServices
#if os(Windows)
import WinSDK
#endif

public protocol WindowsWindowWatchHost: WindowsApplicationHost, DesktopWindowWatchHost {
    func windowWatch(for window: AnyObject) -> WindowsWindowWatch?
}

public extension WindowsWindowWatchHost {
    func desktopWindowWatch(for window: AnyObject) -> DesktopWindowWatching? { windowWatch(for: window) }

    func setEnabled(_ enabled: Bool, for window: AnyObject) -> Bool {
        windowWatch(for: window)?.setEnabled(enabled) ?? false
    }

    func focus(_ window: AnyObject) {
        windowWatch(for: window)?.focus()
    }

    func lastUsed(of windows: [AnyObject]) -> AnyObject? {
        windows.max { (windowWatch(for: $0)?.lastFocus ?? 0) < (windowWatch(for: $1)?.lastFocus ?? 0) }
    }
}

public final class WindowsWindowWatch: DesktopWindowWatch<UInt32> {
    struct Snapshot: Equatable {
        let raw: DesktopWindowStateSnapshot<UInt32>

        var state: PlatformWindowState { raw.state }
        var dpi: UInt32 { raw.scale }

        init(foreground: Bool, shown: Bool, minimized: Bool = false, occluded: Bool = false, dpi: UInt32 = 96) {
            raw = DesktopWindowStateSnapshot(focused: foreground, shown: shown, minimized: minimized, occluded: occluded, scale: dpi)
        }
    }

    var controls: (setEnabled: (Bool) -> Bool, focus: () -> Void)?

    init(_ initial: Snapshot) { super.init(initial: initial.raw) }

    public func setEnabled(_ enabled: Bool) -> Bool { controls?.setEnabled(enabled) ?? false }
    public func focus() { controls?.focus() }

    func update(_ snapshot: Snapshot) { commit(snapshot.raw) }

    public override func willClose() { controls = nil }
}

#if os(Windows)
extension WindowsWindowWatch {
    private struct Registration {
        let window: HWND
        let owner: DWORD
        weak var watch: WindowsWindowWatch?
    }

    private static let lock = NSLock()
    private static var nextWatchID: UINT_PTR = 0
    private static var watches: [UINT_PTR: Registration] = [:]

    private static var peers: [Registration] {
        let owner = GetCurrentThreadId()
        return lock.withLock { watches.values.filter { $0.owner == owner } }
    }

    private static func refreshPeers() {
        for peer in peers {
            peer.watch?.update(Snapshot(peer.window))
        }
    }

    public convenience init?(window: HWND) {
        let owner = GetWindowThreadProcessId(window, nil)
        guard owner == GetCurrentThreadId() else { return nil }
        self.init(Snapshot(window))
        controls = (setEnabled: { IsWindowEnabled(window) != $0 && EnableWindow(window, $0) == $0 }, focus: {
            if IsIconic(window) {
                ShowWindow(window, SW_RESTORE)
            } else if !IsWindowVisible(window) {
                ShowWindow(window, SW_SHOW)
            }
            SetForegroundWindow(window)
        })
        let id = Self.lock.withLock {
            Self.nextWatchID += 1
            Self.watches[Self.nextWatchID] = Registration(window: window, owner: owner, watch: self)
            return Self.nextWatchID
        }
        guard SetWindowSubclass(window, Self.procedure, id, 0) else {
            Self.lock.withLock { Self.watches[id] = nil }
            return nil
        }
        keep(PlatformBlockObservation {
            Self.lock.withLock { Self.watches[id] = nil }
            if owner == GetCurrentThreadId() {
                Self.detach(window, id)
            } else {
                PostMessageW(window, UINT(WM_NULL), 0, 0)
            }
        })
        Self.refreshPeers()
    }

    private static func detach(_ window: HWND?, _ id: UINT_PTR) {
        RemoveWindowSubclass(window, procedure, id)
        refreshPeers()
    }

    private static let procedure: SUBCLASSPROC = { window, message, wParam, lParam, id, _ in
        let code = Int32(bitPattern: message)
        if code == WM_NULL && lock.withLock({ watches[id] == nil }) {
            detach(window, id)
        } else if code == WM_NCDESTROY {
            lock.withLock { watches[id]?.watch }?.close()
        }
        let result = DefSubclassProc(window, message, wParam, lParam)
        switch code {
        case WM_WINDOWPOSCHANGED, WM_NCDESTROY:
            refreshPeers()
        case WM_ACTIVATE, WM_NCACTIVATE, WM_SETFOCUS, WM_KILLFOCUS, WM_SIZE, WM_SHOWWINDOW,
             WM_DISPLAYCHANGE, WM_DPICHANGED, WM_DWMCOMPOSITIONCHANGED, WM_PAINT:
            if let window, let watch = lock.withLock({ watches[id]?.watch }) {
                let deactivated = code == WM_ACTIVATE && wParam & 0xffff == WPARAM(WA_INACTIVE)
                let checkCover = code != WM_PAINT || !watch.state.isVisible
                watch.update(Snapshot(window, deactivated: deactivated, checkCover: checkCover))
            }
        default:
            break
        }
        return result
    }
}

private extension WindowsWindowWatch.Snapshot {
    init(_ window: HWND, deactivated: Bool = false, checkCover: Bool = true) {
        let shown = IsWindowVisible(window)
        let minimized = IsIconic(window)
        self.init(foreground: !deactivated && GetForegroundWindow() == window, shown: shown, minimized: minimized,
                  occluded: shown && !minimized && Self.isOccluded(window, checkCover: checkCover), dpi: GetDpiForWindow(window))
    }

    private static func isCloaked(_ window: HWND) -> Bool {
        var cloaked: DWORD = 0
        DwmGetWindowAttribute(window, DWORD(DWMWA_CLOAKED.rawValue), &cloaked, DWORD(MemoryLayout<DWORD>.size))
        return cloaked != 0
    }

    private static func isCovered(_ window: HWND) -> Bool {
        var candidates = Set(WindowsWindowWatch.peers.map(\.window))
        candidates.remove(window)
        guard !candidates.isEmpty else { return false }
        var rect = RECT()
        guard GetWindowRect(window, &rect), let remaining = CreateRectRgnIndirect(&rect) else { return false }
        defer { DeleteObject(remaining) }
        var above = window
        var seen: Set<HWND> = [window]
        while !candidates.isEmpty, let next = GetWindow(above, UINT(GW_HWNDPREV)), seen.insert(next).inserted {
            above = next
            guard candidates.remove(next) != nil, IsWindowVisible(next), !IsIconic(next),
                  GetWindowLongW(next, GWL_EXSTYLE) & (WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_NOREDIRECTIONBITMAP) == 0,
                  GetWindowRect(next, &rect), RectInRegion(remaining, &rect), !isCloaked(next),
                  let cover = CreateRectRgnIndirect(&rect) else { continue }
            defer { DeleteObject(cover) }
            if GetWindowRgn(next, cover) != 0 { OffsetRgn(cover, rect.left, rect.top) }
            if CombineRgn(remaining, remaining, cover, RGN_DIFF) == NULLREGION { return true }
        }
        return false
    }

    private static func isOccluded(_ window: HWND, checkCover: Bool) -> Bool {
        guard MonitorFromWindow(window, DWORD(MONITOR_DEFAULTTONULL)) != nil, !isCloaked(window) else { return true }
        if let dc = GetDCEx(window, nil, DWORD(DCX_WINDOW | DCX_CACHE | DCX_CLIPSIBLINGS)) {
            defer { ReleaseDC(window, dc) }
            var clip = RECT()
            if GetClipBox(dc, &clip) == NULLREGION { return true }
        }
        return checkCover && isCovered(window)
    }
}
#endif
