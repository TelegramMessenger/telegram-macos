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
        return .window(Int(bitPattern: window.handle), title: title(), width: bounds.width, height: bounds.height)
    }
}

public enum WindowsShareTarget: Equatable {
    case screen(displayDevice: Int)
    case window(UInt)

    init?(id: String) {
        guard let number = id.split(separator: "_").last.flatMap({ Int($0) }) else { return nil }
        if number >= 0, id == PlatformShareSource.identifier(.screen, number) {
            self = .screen(displayDevice: number)
        } else if number != 0, id == PlatformShareSource.identifier(.window, number) {
            self = .window(UInt(bitPattern: number))
        } else {
            return nil
        }
    }

    var id: String {
        switch self {
        case let .screen(device): return PlatformShareSource.identifier(.screen, device)
        case let .window(handle): return PlatformShareSource.identifier(.window, Int(bitPattern: handle))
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

public final class WindowsScreenSharing: PlatformListedScreenSharing {
    public typealias Surface = (content: AnyObject, frames: PlatformVideoSurface)

    private let host: WindowsShareHost
    private let makeSurface: () -> Surface?
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(host: WindowsShareHost, makeSurface: @escaping () -> Surface?,
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 2, $0) }) {
        (self.host, self.makeSurface, self.schedule) = (host, makeSurface, schedule)
    }

    public func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) { (screens, windows) }

    public func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { schedule(read) }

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
        return PlatformShareSource.screens(WindowsDisplayLayout.ordered(active, by: \.monitor).map {
            (number: $0.device, width: $0.monitor.bounds.width, height: $0.monitor.bounds.height)
        })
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
