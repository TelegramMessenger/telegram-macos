import Foundation
import PlatformServices

public struct WindowsShareWindow: Equatable {
    public var window: WindowsWindowRecord
    public var className: String
    public var bounds: WindowsRect
    public var hasOwner: Bool
    public var isAppWindow: Bool

    public init(window: WindowsWindowRecord, className: String, bounds: WindowsRect, hasOwner: Bool = false, isAppWindow: Bool = false) {
        (self.window, self.className, self.bounds) = (window, className, bounds)
        (self.hasOwner, self.isAppWindow) = (hasOwner, isAppWindow)
    }

    func source(ownProcess: Int32, answers: () -> Bool, title: () -> String) -> PlatformShareSource? {
        guard window.handle != 0, window.processIdentifier > 0, window.processIdentifier != ownProcess, window.isTopLevel,
              window.isVisible, !window.isMinimized, !window.isCloaked, !bounds.isEmpty, isAppWindow || !(hasOwner || window.isToolWindow),
              !["", "Progman", "Button"].contains(className), answers() else { return nil }
        let title = title()
        guard title.contains(where: { !$0.isWhitespace }) else { return nil }
        return PlatformShareSource(id: WindowsShareTarget.window(window.handle).id, kind: .window, title: title,
                                   pixelWidth: bounds.width, pixelHeight: bounds.height)
    }
}

public enum WindowsShareTarget: Equatable {
    case screen(displayDevice: Int)
    case window(UInt)

    private static let screenPrefix = "desktop_capturer_screen_"
    private static let windowPrefix = "desktop_capturer_window_"

    init?(id: String) {
        if id.hasPrefix(Self.screenPrefix), let device = Int(id.dropFirst(Self.screenPrefix.count)), device >= 0 {
            self = .screen(displayDevice: device)
        } else if id.hasPrefix(Self.windowPrefix), let handle = Int(id.dropFirst(Self.windowPrefix.count)), handle != 0 {
            self = .window(UInt(bitPattern: handle))
        } else {
            return nil
        }
        guard self.id == id else { return nil }
    }

    var id: String {
        switch self {
        case let .screen(device): return "\(Self.screenPrefix)\(device)"
        case let .window(handle): return "\(Self.windowPrefix)\(Int(bitPattern: handle))"
        }
    }
}

public protocol WindowsShareHost: AnyObject {
    var currentProcessIdentifier: Int32 { get }
    func monitorsOfDisplayDevices() -> [WindowsMonitor?]
    func windowsFromFrontToBack() -> [WindowsShareWindow]
    func answers(_ window: UInt, withinMilliseconds limit: UInt32) -> Bool
    func title(of window: UInt) -> String
    func capture(_ target: WindowsShareTarget, _ settings: PlatformSharePreviewSettings, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation?
}

public final class WindowsScreenSharing: PlatformScreenSharing {
    public typealias Surface = (content: AnyObject, frames: PlatformVideoSurface)

    private let host: WindowsShareHost
    private let makeSurface: () -> Surface?
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(host: WindowsShareHost, makeSurface: @escaping () -> Surface?,
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 2, $0) }) {
        (self.host, self.makeSurface, self.schedule) = (host, makeSurface, schedule)
    }

    public func sources() -> [PlatformShareSource] { screens + windows }

    public func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation {
        var known: [PlatformShareSource] = []
        let watch = PlatformWatch(queue: .main, handler: handler)
        watch.follow(schedule { [weak watch, self] in
            guard let watch else { return }
            known = Self.keepingPlaces(of: known, in: windows)
            watch.refresh { $0(screens + known) }
        })
        return watch
    }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? {
        guard let target = WindowsShareTarget(id: id), let surface = makeSurface() else { return nil }
        return WindowsSharePreview(surface) { [host] in host.capture(target, settings, receive: $0) }
    }

    private var screens: [PlatformShareSource] { Self.screens(host.monitorsOfDisplayDevices()) }

    private var windows: [PlatformShareSource] {
        host.windowsFromFrontToBack().compactMap { window in
            window.source(ownProcess: host.currentProcessIdentifier, answers: { host.answers(window.window.handle, withinMilliseconds: 50) },
                          title: { host.title(of: window.window.handle) })
        }
    }

    static func screens(_ monitorsOfDisplayDevices: [WindowsMonitor?]) -> [PlatformShareSource] {
        let active = monitorsOfDisplayDevices.enumerated().compactMap { device, monitor in
            monitor.flatMap { $0.bounds.isEmpty ? nil : (device: device, monitor: $0) }
        }
        let screens = WindowsDisplayLayout.ordered(active, by: \.monitor)
        return screens.enumerated().map { index, screen in
            PlatformShareSource(id: WindowsShareTarget.screen(displayDevice: screen.device).id, kind: .screen,
                                title: screens.count > 1 ? "Screen \(index + 1)" : "Screen",
                                pixelWidth: screen.monitor.bounds.width, pixelHeight: screen.monitor.bounds.height)
        }
    }

    static func keepingPlaces(of known: [PlatformShareSource], in current: [PlatformShareSource]) -> [PlatformShareSource] {
        let kept = known.compactMap { old in current.first { $0.id == old.id } }
        return kept + current.filter { new in !known.contains { $0.id == new.id } }
    }
}

private final class WindowsSharePreview: PlatformSharePreview {
    let content: AnyObject
    private let frames: PlatformVideoSurface
    private let stream: PlatformCameraStream

    init(_ surface: WindowsScreenSharing.Surface, capture: @escaping (@escaping (PlatformCameraEvent) -> Void) -> PlatformObservation?) {
        (content, frames) = surface
        stream = PlatformCameraStream(permissions: HeadlessCapturePermissions(statuses: [.video: .granted]), open: capture)
    }

    func setRunning(_ running: Bool) {
        if running {
            stream.start(preview: frames) { _ in }
        } else {
            stream.stop()
        }
    }
}
