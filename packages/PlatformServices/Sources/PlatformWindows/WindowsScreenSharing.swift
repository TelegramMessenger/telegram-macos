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
        guard let (kind, number) = PlatformShareSource.target(of: id) else { return nil }
        self = kind == .screen ? .screen(displayDevice: number) : .window(UInt(bitPattern: number))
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
    public typealias Surface = PlatformShareSurface

    private let host: WindowsShareHost
    private let makeSurface: () -> Surface?
    private let schedule: (@escaping () -> Void) -> PlatformObservation

    public init(host: WindowsShareHost, makeSurface: @escaping () -> Surface?,
                schedule: @escaping (@escaping () -> Void) -> PlatformObservation = WindowsScreenSharing.scheduleSourceUpdates) {
        (self.host, self.makeSurface, self.schedule) = (host, makeSurface, schedule)
    }

    #if os(Windows)
    public convenience init(makeSurface: @escaping () -> Surface? = { nil }) {
        self.init(host: NativeWindowsShareHost(), makeSurface: makeSurface)
    }
    #endif

    public func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) { (screens, windows) }

    public func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { schedule(read) }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? {
        guard let target = WindowsShareTarget(id: id), let surface = makeSurface() else { return nil }
        return PortableCameraPreview(surface) { [host] in host.capture(target, settings, receive: $0) }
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
            monitor.map { (device: device, monitor: $0) }
        }
        return PlatformShareSource.screens(WindowsMonitor.ordered(active, by: \.monitor).map {
            (number: $0.device, width: $0.monitor.bounds.width, height: $0.monitor.bounds.height)
        })
    }

    static func videoFrame(width: Int, height: Int, bgra: [UInt8]) -> PlatformVideoFrame? {
        guard PlatformVideoFrame.bytes(width: width, height: height) > 0, bgra.count == width * height * 4 else { return nil }
        var rgba = bgra
        for index in stride(from: 0, to: rgba.count - 3, by: 4) {
            rgba.swapAt(index, index + 2)
            rgba[index + 3] = 255
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba))).flatMap { PlatformVideoFrame($0) }
    }
}
