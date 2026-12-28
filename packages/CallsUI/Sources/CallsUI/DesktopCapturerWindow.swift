import InputDataUI
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public final class DesktopCapturerWindow: DesktopCapturePicker {
    public var mode: VideoSourceMacMode { session.mode }
    private weak var window: HandlerWindow?
    private let session: DesktopCaptureSession
    private var controller: LoomScreenController?

    public func matchLevel(of window: PlatformWindow) { self.window?.matchLevel(of: window) }

    fileprivate init(session: DesktopCaptureSession) { self.session = session }

    fileprivate func present(_ controller: LoomScreenController, devices: DevicesContext) {
        let window = Hosts.current.pickerWindow(controller, name: "DesktopCapturerWindow", size: CGSize(width: 700, height: 600))
        window.closeInterceptor = { [self] in orderOut(); return false }
        window.set(.Escape, nil, with: self, priority: .low) { [weak controller] _ in controller?.handle("windowKey", [.string("escape")]); return .invoked }
        (self.window, self.controller) = (window, controller)
        orderFront()
        session.start(devices: devices.signal, exposure: window.exposure) { [weak controller] in controller?.handle("captureChanged", [$0]) }
    }

    public func orderFront() { window?.makeKeyAndOrderFront(nil) }

    public func orderOut() {
        window?.closeInterceptor = nil
        window?.orderOut(nil)
    }

    public func updateDefaultMuted(_ defaultMuted: Bool) { controller?.handle("muteChanged", [.bool(defaultMuted)]) }
}

public func presentDesktopCapturerWindow(
    mode: VideoSourceMacMode,
    select: @escaping (DesktopCaptureSelection, Bool) -> Void,
    devices: DevicesContext,
    microIsOff: Bool,
    context: (any AccountContextProtocol)?
) -> DesktopCapturerWindow? {
    guard mode != .video || Platform.current.captureDevices.cameras(includingMuxed: true).contains(where: { $0.capturesVideo }),
          let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
    let session = DesktopCaptureSession(mode: mode)
    let picker = DesktopCapturerWindow(session: session)
    guard let controller = LoomScreens.controller("calls.desktopcapturer", environment: environment, account: context,
        state: ["muted": .bool(microIsOff)], native: ["media": session.controls, "layers": session.layers], onResult: { [weak picker] result in
            picker?.orderOut()
            session.complete(result, select: select)
        }) as? LoomScreenController else { return nil }
    picker.present(controller, devices: devices)
    return picker
}
