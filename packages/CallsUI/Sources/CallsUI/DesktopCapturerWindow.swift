import AppKit
import AVFoundation
import InputDataUI
import LoomCore
import TelegramCallsCore
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TgVoipWebrtc
import TGUIKit

public final class DesktopCapturerWindow: Window {
    public let mode: VideoSourceMacMode
    private let session: DesktopCapturerSession
    private var controller: ViewController?

    fileprivate init(mode: VideoSourceMacMode, session: DesktopCapturerSession) {
        self.mode = mode
        self.session = session

        let size = NSSize(width: 700, height: 600)
        let origin = NSScreen.main.map { screen in
            NSPoint(
                x: floorToScreenPixels(System.backingScale, (screen.frame.width - size.width) / 2),
                y: floorToScreenPixels(System.backingScale, (screen.frame.height - size.height) / 2)
            )
        } ?? .zero
        super.init(contentRect: NSRect(origin: origin, size: size), styleMask: [.fullSizeContentView, .borderless, .closable, .titled], backing: .buffered, defer: true)
        minSize = size
        name = "DesktopCapturerWindow"
        titlebarAppearsTransparent = true
        titleVisibility = .visible
        animationBehavior = .alertPanel
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isOpaque = true
        level = .normal
        toolbar = NSToolbar(identifier: "window")
        toolbar?.showsBaselineSeparator = false
        initSaver()
    }

    fileprivate func present(_ controller: ViewController) {
        self.controller = controller
        contentView = controller.view
        makeKeyAndOrderFront(nil)
        session.bindVisibility(to: self)
    }

    public override func orderFront(_ sender: Any?) {
        super.orderFront(sender)
        session.updateVisibility(of: self)
    }

    public override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        session.updateVisibility(of: self)
    }

    public override func close() {
        super.close()
        session.updateVisibility(of: self)
    }

    public func updateDefaultMuted(_ defaultMuted: Bool) {
        session.defaultMuted.set(defaultMuted)
    }
}

extension VideoSourceMac {
    
    public var mode: VideoSourceMacMode {
        if self is DesktopCaptureSourceMac {
            return .screencast
        } else if let device = self as? CameraCaptureDevice {
            if device.device.hasMediaType(.muxed) {
                return .screencast
            } else {
                return .video
            }
        } else {
            return .video
        }
    }
}

public func presentDesktopCapturerWindow(
    mode: VideoSourceMacMode,
    select: @escaping (VideoSourceMac, Bool) -> Void,
    devices: DevicesContext,
    microIsOff: Bool,
    context: (any AccountContextProtocol)?
) -> DesktopCapturerWindow? {
    guard DesktopCapturerLoomLibrary.canPresent(mode),
          let environment = CallSettingsHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()),
          let stripEnvironment = InputDataUIHooks.shared.loomEnvironment(theme) else { return nil }
    let list = DesktopCaptureListSession(devices: devices, mode: mode)
    guard let stripController = LoomScreens.controller("calls.desktopcapture", environment: stripEnvironment, native: ["session": list]) else { return nil }
    let session = DesktopCapturerSession(list: list, strip: stripController, microIsOff: microIsOff)
    let window = DesktopCapturerWindow(mode: mode, session: session)
    guard let controller = DesktopCapturerController(
        environment: DesktopCapturerLoomLibrary.environment(environment),
        account: context,
        initialState: ["micOn": .bool(!microIsOff)],
        libraries: DesktopCapturerLoomLibrary.make(context: session),
        media: session.media,
        onResult: { [weak window] result in
            window?.orderOut(nil)
            session.complete(result, select: select)
        }
    ) else { return nil }
    window.present(controller)
    return window
}
