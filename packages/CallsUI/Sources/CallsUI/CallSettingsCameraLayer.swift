import Foundation
import AVFoundation
import TelegramContext
import InputDataUI
import TelegramTheme
import TelegramCallsCore
import LoomCore
import LoomUI

final class CallSettingsCameraLayer: LoomLayerProvider {
    static let make: LoomHostedLayerFactory = { element in
        let source = element.style.image
        guard source.hasPrefix("camera:"), let device = AVCaptureDevice(uniqueID: String(source.dropFirst("camera:".count))) else { return nil }
        return CallSettingsCameraLayer(device: device)
    }

    private let capture: DesktopCaptureCameraPreview
    var nativeContent: LoomHostLayer { capture.layer }

    init(device: AVCaptureDevice) {
        capture = DesktopCaptureCameraPreview(input: try? AVCaptureDeviceInput(device: device), isMirrored: true, gravity: .resizeAspectFill)
        capture.setRunning(true)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
}
