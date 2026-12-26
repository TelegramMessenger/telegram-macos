import Foundation

public protocol PlatformTrackedWindow: PlatformWindow {
    var isVisible: Bool { get }
    var ignoresMouseEvents: Bool { get }
    var staysOnTop: Bool { get }
}

public extension PlatformTrackedWindow {
    var staysOnTop: Bool { false }
}

public enum PlatformWindowChange { case raised, changed, closing }

public protocol PlatformWindowTracking: AnyObject {
    func track(_ window: PlatformTrackedWindow, _ change: PlatformWindowChange)
}

public extension PlatformApplication {
    func track(_ window: PlatformTrackedWindow, _ change: PlatformWindowChange) {
        (self as? PlatformWindowTracking)?.track(window, change)
    }
}

final class DesktopWindows {
    struct Surroundings {
        let isActive: Bool
        let isVisible: Bool
        let isMinimized: Bool
    }

    private final class Record {
        weak var window: PlatformTrackedWindow?
        let observers = PlatformWindowObservers()
        var state = PlatformWindowState()
        var scale: CGFloat = 1
        var isClosing = false

        init(_ window: PlatformTrackedWindow) { self.window = window }

        var level: Int { window.map { !$0.canBecomeKey ? 2 : $0.staysOnTop ? 1 : 0 } ?? 0 }
    }

    private let surroundings: (_ isAlone: Bool) -> Surroundings
    private var records: [Record] = []

    init(_ surroundings: @escaping (_ isAlone: Bool) -> Surroundings) { self.surroundings = surroundings }

    var all: [PlatformTrackedWindow] { records.compactMap(\.window) }
    var key: PlatformTrackedWindow? { around.isActive ? focused : nil }
    private var focused: PlatformTrackedWindow? { all.first { $0.isVisible && $0.isKeyWindow } }
    private var around: Surroundings { surroundings(all.filter { $0.isVisible && $0.canBecomeKey && !$0.staysOnTop }.count < 2) }

    func track(_ window: PlatformTrackedWindow, _ change: PlatformWindowChange) {
        let record = record(of: window)
        switch change {
        case .raised: raise(record)
        case .changed: break
        case .closing: record.isClosing = true
        }
        refresh()
    }

    func refresh() {
        for record in records { deliver(record) }
    }

    func state(of window: PlatformTrackedWindow) -> PlatformWindowState {
        guard window.isVisible else { return PlatformWindowState(canBecomeMain: window.canBecomeKey) }
        let around = window.staysOnTop ? surroundings(false) : around
        return PlatformWindowState(isKey: around.isActive && focused === window, isVisible: around.isVisible, isMinimized: around.isMinimized,
                                   isOrderedIn: true, canBecomeMain: window.canBecomeKey)
    }

    func observe(_ window: PlatformTrackedWindow, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        let record = record(of: window)
        deliver(record)
        return record.observers.add(events, handler)
    }

    func hit(at point: CGPoint, below number: Int = 0) -> PlatformTrackedWindow? {
        var candidates = all[...]
        if number != 0 {
            guard let index = candidates.firstIndex(where: { $0.windowNumber == number }) else { return nil }
            candidates = candidates[(index + 1)...]
        }
        return candidates.first { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.normalized.covers(point) && ($0.staysOnTop ? surroundings(false) : around).isVisible }
    }

    func above(_ window: PlatformWindow) -> [PlatformTrackedWindow] {
        let windows = all
        guard let index = windows.firstIndex(where: { $0 === window }) else { return [] }
        return windows[..<index].filter(\.isVisible)
    }

    private func record(of window: PlatformTrackedWindow) -> Record {
        records.removeAll { $0.window == nil }
        if let record = records.first(where: { $0.window === window }) { return record }
        let record = Record(window)
        records.append(record)
        (record.state, record.scale) = (state(of: window), window.backingScaleFactor)
        return record
    }

    private func raise(_ record: Record) {
        records.removeAll { $0 === record }
        let level = record.level
        records.insert(record, at: records.firstIndex { $0.level <= level } ?? records.endIndex)
    }

    private func deliver(_ record: Record) {
        record.observers.deliver {
            if record.isClosing {
                record.isClosing = false
                return [.close]
            }
            guard let window = record.window else { return nil }
            let now = state(of: window), scale = window.backingScaleFactor
            guard now != record.state || scale != record.scale else { return nil }
            defer { (record.state, record.scale) = (now, scale) }
            return now.events(since: record.state) + (scale == record.scale ? [] : [.scale])
        }
    }
}
