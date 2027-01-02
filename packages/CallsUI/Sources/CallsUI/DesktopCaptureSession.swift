import Foundation
import InputDataUI
import LoomApp
import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramTheme
import TelegramUtils

public func presentDesktopCapturerWindow(
    mode: VideoSourceMacMode,
    select: @escaping (DesktopCaptureSelection, Bool) -> Void,
    devices: DevicesContext,
    microIsOff: Bool,
    context: (any AccountContextProtocol)?
) -> (any DesktopCapturePicker)? {
    guard mode != .video || Platform.current.captureDevices.cameras(includingMuxed: true).contains(where: { $0.capturesVideo }),
          let environment = InputDataUIHooks.loomEnvironment(darkAppearance) else { return nil }
    let session = DesktopCaptureSession(mode: mode)
    guard let controller = LoomScreens.controller("calls.desktopcapturer", environment: environment, account: context,
        state: ["muted": .bool(microIsOff)], native: ["media": session.controls, "layers": session.layers], onResult: { [weak session] result in
            guard let session else { return }
            session.orderOut()
            session.complete(result, select: select)
        }) as? LoomScreenController else { return nil }
    let window = Hosts.current.pickerWindow(controller, name: "DesktopCapturerWindow", size: CGSize(width: 700, height: 600))
    session.window = window
    session.controller = controller
    window.closeInterceptor = { session.orderOut(); return false }
    window.set(.Escape, nil, with: session, priority: .low) { [weak controller] _ in controller?.handle("windowKey", [.string("escape")]); return .invoked }
    session.orderFront()
    session.start(devices: devices.signal, exposure: window.exposure) { [weak controller] in controller?.handle("captureChanged", [$0]) }
    return session
}

final class DesktopCaptureSession: DesktopCapturePicker {
    fileprivate weak var window: HandlerWindow?
    fileprivate var controller: LoomScreenController?
    private lazy var microphone = DesktopCapturerMicrophoneLayer()
    let mode: VideoSourceMacMode
    private let sources = DesktopCaptureSources()
    var cameras: [CameraCaptureDevice] = []
    private var camerasLoaded = false
    private var lists: DesktopCaptureSources.Lists?
    private var sharingAccess: Bool
    private var cameraAccess = DesktopCaptureSession.cameraAuthorized
    private var publish: ((Value) -> Void)?
    private var published: Value?
    private let disposables = DisposableSet()
    private let visibility = ValuePromise<Bool>(false, ignoreRepeated: true)

    private static var cameraAuthorized: Bool { Platform.current.capturePermissions.status(of: .video) == .granted }

    init(mode: VideoSourceMacMode) {
        self.mode = mode
        sharingAccess = mode == .screencast && Platform.current.screens.requestCaptureAccess()
    }

    deinit { disposables.dispose() }

    func matchLevel(of window: PlatformWindow) { self.window?.matchLevel(of: window) }
    func orderFront() { window?.makeKeyAndOrderFront(nil) }

    func orderOut() {
        window?.closeInterceptor = nil
        window?.orderOut(nil)
    }

    func updateDefaultMuted(_ defaultMuted: Bool) { controller?.handle("muteChanged", [.bool(defaultMuted)]) }

    func start(devices: Signal<IODevices, NoError>, exposure: Signal<Bool, NoError>,
               wait: (Double) -> Signal<Never, NoError> = { .complete() |> suspendAwareDelay($0, queue: .mainQueue()) },
               _ update: @escaping (Value) -> Void) {
        publish = update
        disposables.add(exposure.start(next: visibility.set))
        func poll(every interval: Double, _ tick: @escaping (DesktopCaptureSession) -> Void) {
            let loop = wait(interval) |> beforeStarted { [weak self] in if let self { tick(self) } } |> restart
            disposables.add((visibility.get() |> mapToSignal { $0 ? loop : .complete() }).start())
        }
        if mode == .video, Platform.current.capturePermissions.status(of: .video) == .undetermined {
            disposables.add((requestCameraPermission() |> deliverOnMainQueue).start(next: { [weak self] granted in
                guard let self else { return }
                cameraAccess = granted
                push()
            }))
        }
        disposables.add((devices |> deliverOnMainQueue).start(next: { [weak self] devices in
            guard let self else { return }
            cameras = devices.camera.filter { !$0.isSuspended && $0.isConnected && (self.mode == .screencast ? $0.capturesMuxedMedia : $0.capturesVideo) }.map(CameraCaptureDevice.init)
            camerasLoaded = true
            push()
        }))
        if mode == .screencast {
            poll(every: 2) { session in
                session.lists = session.sources.lists()
                session.push()
            }
        }
        poll(every: 5) { session in
            session.sharingAccess = Platform.current.screens.captureAvailable
            session.cameraAccess = Self.cameraAuthorized
            session.push()
        }
        push()
    }

    private static func id(_ camera: CameraCaptureDevice) -> String { "camera:" + camera.uniqueKey() }
    private static func id(_ source: DesktopCaptureSource) -> String { "desktop:" + source.key }

    private static func sourceRecords(_ sources: [DesktopCaptureSource]) -> Value {
        .list(sources.map { .record(["id": .string(id($0)), "title": .string($0.title)]) })
    }

    private func push() {
        guard let publish else { return }
        let value: Value = .record([
            "ready": .bool(mode == .video || lists != nil),
            "mode": .string(mode == .video ? "camera" : "screen"),
            "camerasLoaded": .bool(camerasLoaded),
            "cameras": .list(cameras.map { .record(["id": .string(Self.id($0)), "title": .string($0.title())]) }),
            "screens": Self.sourceRecords(lists?.screens ?? []),
            "windows": Self.sourceRecords(lists?.windows ?? []),
            "cameraAccess": .bool(cameraAccess),
            "sharingAccess": .bool(sharingAccess),
        ])
        guard value != published else { return }
        published = value
        publish(value)
    }

    func source(_ id: String) -> DesktopCaptureSelection? {
        if let camera = cameras.first(where: { Self.id($0) == id }) { return .camera(camera) }
        return lists.flatMap { ($0.screens + $0.windows).first { Self.id($0) == id } }.map(DesktopCaptureSelection.desktop)
    }

    private func capture(_ element: LoomMediaSlot) -> (id: String, tile: Bool)? {
        let name = element.image, preview = "desktopCapturer:preview:", tile = "desktopCapture:"
        if name.hasPrefix(preview) { return (String(name.dropFirst(preview.count)), false) }
        guard element.kind == .media, name.hasPrefix(tile) else { return nil }
        return (String(name.dropFirst(tile.count)), true)
    }

    var controls: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self, let (id, tile) = capture(element), case let .desktop(source)? = source(id) else { return nil }
            let size = element.frame.size
            let fullSize = size.width > 0 ? size : CGSize(width: 660, height: 360)
            let preview = tile ? CGSize(width: 135, height: 90).multipliedByScreenScale() : fullSize
            return DesktopCapturerNativePreview(source: source, size: preview, tile: tile, visibility: visibility.get())
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self else { return nil }
            if element.image.hasPrefix(DesktopCapturerMicrophoneLayer.prefix) { return microphone }
            guard let (id, tile) = capture(element), let camera = cameras.first(where: { Self.id($0) == id }) else { return nil }
            return DesktopCaptureCameraLayer(cameraID: camera.device.uniqueID, fills: tile, visibility: visibility.get(), startDelay: tile ? 0.07 : 0)
        }
    }

    func complete(_ value: Value, select: (DesktopCaptureSelection, Bool) -> Void) {
        guard case let .record(result) = value,
              let selected = result["id"]?.asString.flatMap(source),
              let microphone = result["microphone"] else { return }
        select(selected, microphone.isTruthy)
    }
}

final class DesktopCaptureGate {
    private let startDelay: Double
    private let start, stop: () -> Void
    private let delay = MetaDisposable()
    private let window = MetaDisposable()
    private var playable = false
    private var windowVisible = false
    private var active = false

    init(window: Signal<Bool, NoError>, startDelay: Double, start: @escaping () -> Void, stop: @escaping () -> Void) {
        (self.startDelay, self.start, self.stop) = (startDelay, start, stop)
        self.window.set(window.start(next: { [weak self] visible in
            self?.windowVisible = visible
            self?.refresh()
        }))
    }

    deinit {
        delay.dispose()
        window.dispose()
        stop()
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        refresh()
    }

    private func refresh() {
        let next = playable && windowVisible
        guard next != active else { return }
        active = next
        if !next {
            delay.set(nil)
            stop()
        } else if startDelay > 0 {
            delay.set((Signal<NoValue, NoError>.complete() |> SwiftSignalKit.delay(startDelay, queue: .mainQueue())).start(completed: start))
        } else {
            start()
        }
    }
}
