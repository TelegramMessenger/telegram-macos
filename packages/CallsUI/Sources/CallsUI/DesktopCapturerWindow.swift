import AVFoundation
import InputDataUI
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TgVoipWebrtc
import LoomAppKit

public final class DesktopCapturerWindow {
    public let mode: VideoSourceMacMode
    public private(set) weak var window: Window?
    private let session: DesktopCaptureSession
    private var controller: LoomScreenController?

    public var level: NSWindow.Level {
        get { window?.level ?? .normal }
        set { window?.level = newValue }
    }

    fileprivate init(mode: VideoSourceMacMode, session: DesktopCaptureSession) {
        self.mode = mode
        self.session = session
    }

    fileprivate func present(_ controller: LoomScreenController) {
        let size = NSSize(width: 700, height: 600)
        let origin = Platform.current.screens.main.map {
            NSPoint(x: $0.frame.minX + floorToScreenPixels(System.backingScale, ($0.frame.width - size.width) / 2), y: $0.frame.minY + floorToScreenPixels(System.backingScale, ($0.frame.height - size.height) / 2))
        } ?? .zero
        let window = Window(contentRect: NSRect(origin: origin, size: size), styleMask: [.fullSizeContentView, .borderless, .closable, .titled], backing: .buffered, defer: true)
        window.minSize = size
        window.name = "DesktopCapturerWindow"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.animationBehavior = .alertPanel
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.isOpaque = true
        window.level = .normal
        window.toolbar = NSToolbar(identifier: "window")
        window.toolbar?.showsBaselineSeparator = false
        window.initSaver()
        window.closeInterceptor = { [self] in
            session.setVisible(false)
            return false
        }
        self.window = window
        self.controller = controller
        window.contentView = controller.view
        window.makeKeyAndOrderFront(nil)
        session.followVisibility(of: window)
    }

    public func orderFront(_ sender: Any?) {
        window?.orderFront(sender)
        updateVisibility()
    }

    public func orderOut(_ sender: Any?) {
        window?.orderOut(sender)
        updateVisibility()
    }

    public func updateDefaultMuted(_ defaultMuted: Bool) { controller?.handle("muteChanged", [.bool(defaultMuted)]) }

    private func updateVisibility() {
        if let window { session.updateVisibility(of: window) }
    }
}

public func presentDesktopCapturerWindow(
    mode: VideoSourceMacMode,
    select: @escaping (VideoSourceMac, Bool) -> Void,
    devices: DevicesContext,
    microIsOff: Bool,
    context: (any AccountContextProtocol)?
) -> DesktopCapturerWindow? {
    guard mode != .video || AVCaptureDevice.devices(for: .video).contains(where: { $0.isConnected && !$0.isSuspended }),
          let environment = InputDataUIHooks.shared.loomEnvironment(TelegramThemeHooks.shared.darkAppearance()) else { return nil }
    let session = DesktopCaptureSession(devices: devices, mode: mode)
    let picker = DesktopCapturerWindow(mode: mode, session: session)
    guard let controller = LoomScreens.make(
        .bundled(id: "calls.desktopcapturer", bundle: .module),
        environment: environment,
        account: context,
        state: ["micOn": .bool(!microIsOff)],
        media: session.controls,
        layers: session.layers,
        onResult: { [weak picker] result in
            picker?.orderOut(nil)
            session.complete(result, select: select)
        }
    ) as? LoomScreenController else { return nil }
    picker.present(controller)
    session.start { [weak controller] in controller?.handle("captureChanged", [$0]) }
    return picker
}
