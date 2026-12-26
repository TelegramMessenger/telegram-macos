import Foundation
import PlatformServices
import Strings
#if canImport(TgVoipWebrtc)
import TgVoipWebrtc
#endif

public final class CameraCaptureDevice: ValueEquatable {
    public let device: PlatformCaptureInput
    public init(_ device: PlatformCaptureInput) {
        self.device = device
    }
    public func deviceIdKey() -> String {
        return self.device.uniqueID
    }
    public func title() -> String {
        return device.localizedName
    }
    public func uniqueKey() -> String {
        return self.device.uniqueID
    }
    public func isValueEqual(to rhs: CameraCaptureDevice) -> Bool {
        return self.device.uniqueID == rhs.device.uniqueID
    }
}

public struct DesktopCaptureSource {
    public let key, title, deviceId: String
    let makePreview: (PlatformSharePreviewSettings) -> PlatformSharePreview?

    public func preview(size: CGSize, framesPerSecond: Double, showsCursor: Bool) -> PlatformSharePreview? {
        makePreview(PlatformSharePreviewSettings(maximumWidth: Int(size.width), maximumHeight: Int(size.height), framesPerSecond: framesPerSecond, showsCursor: showsCursor))
    }
}

public enum DesktopCaptureSelection {
    case desktop(DesktopCaptureSource)
    case camera(CameraCaptureDevice)

    public func deviceIdKey() -> String {
        switch self {
        case let .desktop(source): source.deviceId
        case let .camera(camera): camera.deviceIdKey()
        }
    }

    public var isScreencast: Bool {
        switch self {
        case .desktop: true
        case let .camera(camera): camera.device.capturesMuxedMedia
        }
    }

    public func deliver(to select: @escaping (DesktopCaptureSelection) -> Void) {
        switch self {
        case .desktop: select(self)
        case .camera: Platform.current.captureDevices.afterCameraPreviewChanges { select(self) }
        }
    }
}

public protocol DesktopCapturePicker: AnyObject {
    var mode: VideoSourceMacMode { get }
    func matchLevel(of window: PlatformWindow)
    func orderFront()
    func orderOut()
    func updateDefaultMuted(_ defaultMuted: Bool)
}

public final class DesktopCaptureSources {
    public typealias Lists = (screens: [DesktopCaptureSource], windows: [DesktopCaptureSource])

    private let sharing: PlatformScreenSharing?
    #if canImport(TgVoipWebrtc)
    private let screens = DesktopCaptureSourceManagerMac(_s: ()), windows = DesktopCaptureSourceManagerMac(_w: ())
    #endif

    public init(sharing: PlatformScreenSharing? = Platform.current.screenSharing) { self.sharing = sharing }

    public func lists() -> Lists {
        guard let sharing else {
            #if canImport(TgVoipWebrtc)
            return (Self.list(screens), Self.list(windows))
            #else
            return ([], [])
            #endif
        }
        let sources = sharing.sources()
        func list(_ kind: PlatformShareSource.Kind) -> [DesktopCaptureSource] {
            sources.filter { $0.kind == kind }.map { source in
                DesktopCaptureSource(key: source.id, title: source.title, deviceId: source.id) { sharing.preview(of: source.id, $0) }
            }
        }
        return (list(.screen), list(.window))
    }

    #if canImport(TgVoipWebrtc)
    private final class Preview: PlatformSharePreview {
        let content: AnyObject
        private weak var manager: DesktopCaptureSourceManagerMac?
        private let scope: DesktopCaptureSourceScopeMac

        init(_ manager: DesktopCaptureSourceManagerMac, _ scope: DesktopCaptureSourceScopeMac) {
            (content, self.manager, self.scope) = (manager.create(forScope: scope), manager, scope)
        }

        func setRunning(_ running: Bool) { running ? manager?.start(scope) : manager?.stop(scope) }
    }

    private static func list(_ manager: DesktopCaptureSourceManagerMac) -> [DesktopCaptureSource] {
        manager.list().map { source in
            DesktopCaptureSource(key: source.uniqueKey(), title: source.title(), deviceId: source.deviceIdKey()) {
                let size = CGSize(width: $0.maximumWidth, height: $0.maximumHeight)
                return Preview(manager, DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: size, fps: $0.framesPerSecond, captureMouse: $0.showsCursor)))
            }
        }
    }
    #endif
}
