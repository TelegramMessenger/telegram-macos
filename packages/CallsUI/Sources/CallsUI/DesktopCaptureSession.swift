import Foundation
import InputDataUI
import LoomCore
import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramUtils

extension DesktopCaptureSelection {
    func deliver(to select: @escaping (DesktopCaptureSelection) -> Void) {
        switch self {
        case .desktop: select(self)
        case .camera: Platform.current.captureDevices.afterCameraPreviewChanges { select(self) }
        }
    }
}

final class DesktopCaptureSession {
    private lazy var microphone = DesktopCapturerMicrophoneLayer()
    private struct Access: Equatable {
        let sharing, camera: Bool
    }

    private let devices: DevicesContext
    let mode: VideoSourceMacMode
    private let sources = DesktopCaptureSources()
    var cameras: [CameraCaptureDevice] = []
    private var camerasLoaded = false
    private var lists: DesktopCaptureSources.Lists = ([], [])
    private var access: Access
    private var publish: ((Value) -> Void)?
    private var published: Value?
    private let disposables = DisposableSet()
    private let visibility = ValuePromise<Bool>(false, ignoreRepeated: true)

    private static var cameraAuthorized: Bool { Platform.current.capturePermissions.status(of: .video) == .granted }

    init(devices: DevicesContext, mode: VideoSourceMacMode) {
        self.devices = devices
        self.mode = mode
        let sharing: Bool
        if mode == .screencast {
            lists = sources.lists()
            sharing = Platform.current.screens.requestCaptureAccess()
        } else {
            sharing = false
        }
        access = Access(sharing: sharing, camera: Self.cameraAuthorized)
    }

    deinit { disposables.dispose() }

    func start(_ update: @escaping (Value) -> Void) {
        publish = update
        subscribe()
        push()
    }

    func setVisible(_ visible: Bool) { visibility.set(visible) }

    private func poll(every interval: Double, _ tick: @escaping (DesktopCaptureSession) -> Void) {
        let step = Signal<NoValue, NoError> { [weak self] subscriber in
            if let self { tick(self) }
            subscriber.putCompletion()
            return EmptyDisposable
        }
        disposables.add(((step |> then(.complete() |> suspendAwareDelay(interval, queue: .mainQueue()))) |> restart).start())
    }

    private func subscribe() {
        if mode == .video, Platform.current.capturePermissions.status(of: .video) == .undetermined {
            disposables.add((requestCameraPermission() |> deliverOnMainQueue).start(next: { [weak self] granted in
                guard let self else { return }
                access = Access(sharing: access.sharing, camera: granted)
                push()
            }))
        }
        disposables.add((devices.signal |> deliverOnMainQueue).start(next: { [weak self] devices in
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
            session.access = Access(sharing: Platform.current.screens.captureAvailable, camera: Self.cameraAuthorized)
            session.push()
        }
    }

    private static func id(_ camera: CameraCaptureDevice) -> String { "camera:" + camera.uniqueKey() }
    private static func id(_ source: DesktopCaptureSource) -> String { "desktop:" + source.key }

    private static func sourceRecords(_ sources: [DesktopCaptureSource]) -> Value {
        .list(sources.map { .record(["id": .string(id($0)), "title": .string($0.title)]) })
    }

    private func push() {
        guard let publish else { return }
        let value: Value = .record([
            "ready": .bool(true),
            "mode": .string(mode == .video ? "camera" : "screen"),
            "camerasLoaded": .bool(camerasLoaded),
            "cameras": .list(cameras.map { .record(["id": .string(Self.id($0)), "title": .string($0.title())]) }),
            "screens": Self.sourceRecords(lists.screens),
            "windows": Self.sourceRecords(lists.windows),
            "cameraAccess": .bool(access.camera),
            "sharingAccess": .bool(access.sharing),
        ])
        guard value != published else { return }
        published = value
        publish(value)
    }

    func source(_ id: String) -> DesktopCaptureSelection? {
        if let camera = cameras.first(where: { Self.id($0) == id }) { return .camera(camera) }
        return (lists.screens + lists.windows).first { Self.id($0) == id }.map { .desktop($0) }
    }

    var windowVisibility: Signal<Bool, NoError> { visibility.get() }

    func cameraLayer(named name: String, prefix: String, fills: Bool, startDelay: Double) -> LoomHostedLayer? {
        guard name.hasPrefix(prefix) else { return nil }
        let id = String(name.dropFirst(prefix.count))
        guard let camera = cameras.first(where: { Self.id($0) == id }) else { return nil }
        return DesktopCaptureCameraLayer(cameraID: camera.device.uniqueID, fills: fills, visibility: windowVisibility, startDelay: startDelay)
    }

    func tileLayer(_ element: Element) -> LoomHostedLayer? {
        guard element.kind == .media else { return nil }
        return cameraLayer(named: element.style.image, prefix: "desktopCapture:", fills: true, startDelay: 0.07)
    }

    func media(_ element: Element) -> LoomNativeControl? {
        let name = element.style.image
        guard element.kind == .media, name.hasPrefix("desktopCapture:") else { return nil }
        guard case let .desktop(source)? = self.source(String(name.dropFirst("desktopCapture:".count))),
              let preview = source.preview(size: CGSize(width: 135, height: 90).multipliedByScreenScale(), framesPerSecond: 0.5, showsCursor: false) else { return nil }
        return DesktopCaptureTileControl(preview, visibility: windowVisibility, startDelay: 0.03)
    }

    static let previewPrefix = "desktopCapturer:preview:"

    var controls: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard let self else { return nil }
            let name = element.style.image
            guard name.hasPrefix(Self.previewPrefix) else { return self.media(element) }
            guard case let .desktop(source)? = self.source(String(name.dropFirst(Self.previewPrefix.count))) else { return nil }
            let size = element.frame.size
            return DesktopCapturerNativePreview(source: source, size: size.width > 0 ? size : CGSize(width: 660, height: 360), visibility: self.windowVisibility)
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            guard let self else { return nil }
            let name = element.style.image
            if name.hasPrefix(DesktopCapturerMicrophoneLayer.prefix) { return microphone }
            if name.hasPrefix(Self.previewPrefix) {
                return self.cameraLayer(named: name, prefix: Self.previewPrefix, fills: false, startDelay: 0)
            }
            return self.tileLayer(element)
        }
    }

    func followVisibility(of window: HandlerWindow) {
        disposables.add(window.exposure.start(next: { [weak self, weak window] _ in
            if let window { self?.updateVisibility(of: window) }
        }))
    }

    func updateVisibility(of window: PlatformWindow) {
        self.setVisible(window.isExposed)
    }

    func complete(_ value: Value, select: @escaping (DesktopCaptureSelection, Bool) -> Void) {
        guard case let .record(result) = value,
              let selected = result["id"]?.asString.flatMap(source),
              let microphone = result["microphone"] else { return }
        selected.deliver { select($0, microphone.isTruthy) }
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

private final class DesktopCaptureTileControl: LoomHostProvider, LoomNativePlaybackControl {
    let nativeHost: LoomHost
    private let gate: DesktopCaptureGate
    var hitPolicy: LoomNativeHitPolicy { .none }
    var playsInBackgroundWindow: Bool { true }
    var clipsToScrollViewport: Bool { true }

    init?(_ preview: PlatformSharePreview, visibility: Signal<Bool, NoError>, startDelay: Double) {
        guard let host = preview.content as? LoomHost else { return nil }
        nativeHost = host
        gate = DesktopCaptureGate(window: visibility, startDelay: startDelay, start: { preview.setRunning(true) }, stop: { preview.setRunning(false) })
    }

    func setPlayable(_ playable: Bool) { gate.setPlayable(playable) }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
