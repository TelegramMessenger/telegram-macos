import Dispatch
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

public final class WindowsWindowWatch {
    struct Snapshot: Equatable {
        let state: PlatformWindowState
        let dpi: UInt32

        init(foreground: Bool, shown: Bool, minimized: Bool = false, occluded: Bool = false, dpi: UInt32 = 96) {
            state = PlatformWindowState(isKey: foreground && shown && !minimized,
                                        isVisible: shown && !minimized && !occluded,
                                        isMinimized: minimized, isOrderedIn: shown)
            self.dpi = dpi
        }
    }

    private struct Observer {
        let events: [PlatformWindowEvent]
        let handler: (PlatformWindowEvent) -> Void
    }

    private var current: Snapshot
    private var pending: Snapshot?
    private var delivering = false
    private var closed = false
    private var observers: [Int: Observer] = [:]
    private var nextID = 0
    private var native: PlatformObservation?
    var controls: (setEnabled: (Bool) -> Bool, focus: () -> Void)?
    private(set) var lastFocus: UInt64 = 0

    init(_ initial: Snapshot) {
        current = initial
        noteFocus()
    }

    public var state: PlatformWindowState { closed ? PlatformWindowState() : current.state }

    public func observe(_ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        guard !closed, !events.isEmpty else { return PlatformBlockObservation {} }
        nextID += 1
        let id = nextID
        observers[id] = Observer(events: events, handler: handler)
        return PlatformBlockObservation { [weak self] in _ = self?.observers.removeValue(forKey: id) }
    }

    public func setEnabled(_ enabled: Bool) -> Bool { controls?.setEnabled(enabled) ?? false }
    public func focus() { controls?.focus() }

    private func noteFocus() {
        if current.state.isKey { lastFocus = DispatchTime.now().uptimeNanoseconds }
    }

    func update(_ snapshot: Snapshot) {
        guard !closed else { return }
        pending = snapshot
        drain()
    }

    func close() {
        guard !closed else { return }
        closed = true
        controls = nil
        pending = nil
        native?.cancel()
        native = nil
        drain()
    }

    private func drain() {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while let next = pending {
            pending = nil
            let previous = current
            guard next != previous else { continue }
            current = next
            let ids = observers.keys.sorted()
            if previous.state.isKey != next.state.isKey {
                noteFocus()
                send(.focus, to: ids)
            }
            if previous.state.isMinimized != next.state.isMinimized { send(.minimization, to: ids) }
            if previous.state.isVisible != next.state.isVisible { send(.occlusion, to: ids) }
            if previous.dpi != next.dpi { send(.scale, to: ids) }
        }
        if closed {
            send(.close, to: observers.keys.sorted())
            var retired: [Int: Observer] = [:]
            swap(&observers, &retired)
        }
    }

    private func send(_ event: PlatformWindowEvent, to ids: [Int]) {
        for id in ids {
            if closed && event != .close { return }
            if let observer = observers[id], observer.events.contains(event) { observer.handler(event) }
        }
    }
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
        native = PlatformBlockObservation {
            Self.lock.withLock { Self.watches[id] = nil }
            if owner == GetCurrentThreadId() {
                Self.detach(window, id)
            } else {
                PostMessageW(window, UINT(WM_NULL), 0, 0)
            }
        }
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
