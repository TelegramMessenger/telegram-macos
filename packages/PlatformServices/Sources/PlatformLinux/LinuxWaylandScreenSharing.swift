import Foundation
import PlatformServices

public protocol PortalScreenCastBus: AnyObject {
    func availableSourceTypes(reply: @escaping (_ types: UInt32?) -> Void)
}

public final class LinuxWaylandScreenSharing: PlatformListedScreenSharing {
    public static let sourceID = "desktop_capturer_pipewire"

    public static func isWaylandSession(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard environment["WAYLAND_DISPLAY"]?.isEmpty == false else { return false }
        return environment["XDG_SESSION_TYPE"]?.hasPrefix("wayland") ?? (environment["DISPLAY"]?.isEmpty != false)
    }

    private let lock = NSLock()
    private let schedule: (@escaping () -> Void) -> PlatformObservation
    private var types: UInt32 = 0

    public init(bus: PortalScreenCastBus, schedule: @escaping (@escaping () -> Void) -> PlatformObservation = { PlatformBlockObservation.repeating(every: 2, $0) }) {
        self.schedule = schedule
        bus.availableSourceTypes { [weak self] types in self?.lock.withLock { self?.types = types ?? 0 } }
    }

    public func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource]) {
        let types = lock.withLock { self.types }
        guard types & 3 != 0 else { return ([], []) }
        return ([PlatformShareSource(id: Self.sourceID, kind: .screen, title: types & 2 != 0 ? "Screen or window" : "Screen", pixelWidth: 0, pixelHeight: 0)], [])
    }

    public func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation { schedule(read) }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
}
