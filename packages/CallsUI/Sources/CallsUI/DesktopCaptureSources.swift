import Foundation
import LoomUI
import PlatformServices
import TelegramCallsCore
#if canImport(TgVoipWebrtc)
import TgVoipWebrtc
#endif

struct DesktopCapturePreview {
    let host: LoomHost
    let start, stop: () -> Void
}

public struct DesktopCaptureSource {
    public let key, title, deviceId: String
    let preview: (_ size: CGSize, _ fps: Double, _ captureMouse: Bool) -> DesktopCapturePreview?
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
}

final class DesktopCaptureSources {
    typealias Lists = (screens: [DesktopCaptureSource], windows: [DesktopCaptureSource])

    private let sharing: PlatformScreenSharing?
    #if canImport(TgVoipWebrtc)
    private let screenManager = DesktopCaptureSourceManagerMac(_s: ()), windowManager = DesktopCaptureSourceManagerMac(_w: ())
    #endif

    init(sharing: PlatformScreenSharing? = Platform.current.screenSharing) { self.sharing = sharing }

    func lists() -> Lists {
        guard let sharing else {
            #if canImport(TgVoipWebrtc)
            return (Self.list(screenManager), Self.list(windowManager))
            #else
            return ([], [])
            #endif
        }
        let sources = sharing.sources()
        func list(_ kind: PlatformShareSource.Kind) -> [DesktopCaptureSource] {
            sources.filter { $0.kind == kind }.map { source in
                DesktopCaptureSource(key: source.id, title: source.title, deviceId: source.id) { size, fps, captureMouse in
                    let settings = PlatformSharePreviewSettings(maximumWidth: Int(size.width), maximumHeight: Int(size.height), framesPerSecond: fps, showsCursor: captureMouse)
                    guard let preview = sharing.preview(of: source.id, settings), let host = preview.content as? LoomHost else { return nil }
                    return DesktopCapturePreview(host: host, start: { preview.setRunning(true) }, stop: { preview.setRunning(false) })
                }
            }
        }
        return (list(.screen), list(.window))
    }

    #if canImport(TgVoipWebrtc)
    private static func list(_ manager: DesktopCaptureSourceManagerMac) -> [DesktopCaptureSource] {
        manager.list().map { source in
            DesktopCaptureSource(key: source.uniqueKey(), title: source.title(), deviceId: source.deviceIdKey()) { size, fps, captureMouse in
                let scope = DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: size, fps: fps, captureMouse: captureMouse))
                return DesktopCapturePreview(host: manager.create(forScope: scope), start: { [weak manager] in manager?.start(scope) }, stop: { [weak manager] in manager?.stop(scope) })
            }
        }
    }
    #endif
}
