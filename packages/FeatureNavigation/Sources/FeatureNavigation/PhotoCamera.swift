import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import TelegramTheme

final class PhotoCamera: LoomScreenLibrary {
    private final class Preview: LoomLayerProvider {
        let nativeContent: LoomHostLayer

        init(_ layer: LoomHostLayer) { nativeContent = layer }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    }

    private let camera: PlatformStoryCamera?, queue = DispatchQueue(label: "PhotoCamera")
    private var isClosed = false, photo: Data?

    private init(_ camera: PlatformStoryCamera?) { self.camera = camera }

    static func open(for window: PlatformWindow, analyticsContext: AnalyticsContext?, camera: PlatformStoryCamera? = Platform.current.makeStoryCamera(), completion: @escaping (Data?) -> Void) {
        let camera = PhotoCamera(camera)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
              LoomScreens.present(LoomScreens.modal("camera.photo", environment: environment, native: ["camera": camera, "analyticsContext": analyticsContext as Any],
                                                    onClose: { completion(camera.photo) }), for: window) else { return completion(nil) }
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let preview = (camera?.previewLayer as? LoomHostLayer).map(Preview.init)
        screen.layers = { $0.style.image == "camera" ? preview : nil }
    }

    func attach(_ screen: LoomScreenController) {
        let show: (String) -> Void = { [weak screen] in screen?.set("camera", .string($0)) }
        guard let camera else { return show("unavailable") }
        camera.onRuntimeError = { show("unavailable") }
        screen.onPublish = { [weak self, weak screen] request in
            guard request == .string("photo") else { return self?.queue.async(execute: camera.switchInput) ?? () }
            camera.capturePhoto { data in
                DispatchQueue.main.async {
                    self?.photo = data
                    screen?.handle("taken", [.bool(data != nil)])
                }
            }
        }
        queue.async { [self, weak screen] in
            camera.configure(preferredDeviceID: nil, allowsAudio: false, recordsVideoNote: false) {}
            guard camera.hasVideoInput else { return show("unavailable") }
            screen?.set("canSwitch", .bool(camera.canSwitch))
            Platform.current.capturePermissions.request(.video) { [self] granted in
                guard granted else { return show("accessDenied") }
                queue.async { [self] in
                    if !isClosed { show(camera.startRunning() ? "ready" : "unavailable") }
                }
            }
        }
    }

    func close() {
        queue.async { [self] in
            isClosed = true
            camera?.stopRunning()
        }
    }
}
