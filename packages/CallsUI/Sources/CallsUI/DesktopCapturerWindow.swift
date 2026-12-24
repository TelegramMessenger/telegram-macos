import InputDataUI
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import TgVoipWebrtc
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public final class DesktopCapturerWindow {
    public var mode: VideoSourceMacMode { session.mode }
    public private(set) weak var window: HandlerWindow?
    private let session: DesktopCaptureSession
    private var controller: LoomScreenController?

    public func matchLevel(of window: PlatformWindow) { self.window?.matchLevel(of: window) }

    fileprivate init(session: DesktopCaptureSession) { self.session = session }

    fileprivate func present(_ controller: LoomScreenController) {
        let window = Hosts.current.pickerWindow(controller, name: "DesktopCapturerWindow", size: CGSize(width: 700, height: 600))
        window.closeInterceptor = { [self] in session.setVisible(false); return false }
        self.window = window
        self.controller = controller
        window.makeKeyAndOrderFront(nil)
        session.followVisibility(of: window)
    }

    public func orderFront(_ sender: Any?) {
        guard let window else { return }
        window.orderFront(sender)
        session.updateVisibility(of: window)
    }

    public func orderOut(_ sender: Any?) {
        guard let window else { return }
        window.orderOut(sender)
        session.updateVisibility(of: window)
    }

    public func updateDefaultMuted(_ defaultMuted: Bool) { controller?.handle("muteChanged", [.bool(defaultMuted)]) }
}

public func presentDesktopCapturerWindow(
    mode: VideoSourceMacMode,
    select: @escaping (VideoSourceMac, Bool) -> Void,
    devices: DevicesContext,
    microIsOff: Bool,
    context: (any AccountContextProtocol)?
) -> DesktopCapturerWindow? {
    guard mode != .video || Platform.current.captureDevices.cameras(includingMuxed: true).contains(where: { $0.capturesVideo }),
          let environment = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    let session = DesktopCaptureSession(devices: devices, mode: mode)
    let picker = DesktopCapturerWindow(session: session)
    guard let controller = LoomScreens.controller("calls.desktopcapturer", environment: environment, account: context,
        state: ["muted": .bool(microIsOff)], native: ["media": session.controls, "layers": session.layers], onResult: { [weak picker] result in
            picker?.orderOut(nil)
            session.complete(result, select: select)
        }) as? LoomScreenController else { return nil }
    picker.present(controller)
    session.start { [weak controller] in controller?.handle("captureChanged", [$0]) }
    return picker
}
