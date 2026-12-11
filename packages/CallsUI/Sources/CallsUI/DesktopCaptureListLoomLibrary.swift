import AVFoundation
import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import SystemPermissions
import TelegramCallsCore
import TelegramUtils
import TgVoipWebrtc
import TGUIKit

enum DesktopCaptureListLoomLibrary {
    static func make(session: DesktopCaptureListSession) -> (libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.desktopCapture])
        libraries.implementSource("desktopCapture.state") { _, _, update in
            session.start(update)
            return { [weak session] in session?.stop() }
        }
        libraries.implementAction("desktopCapture.select") { args, _ in
            guard let id = args.first?.asString else { return }
            session.select(id)
        }
        return (libraries, { [weak session] element, _ in session?.media(element) })
    }
}

public final class DesktopCaptureListSession {
    private struct Access: Equatable {
        let sharing: Bool
        let camera: Bool
    }

    private let devices: DevicesContext
    private let mode: VideoSourceMacMode
    private let windows = DesktopCaptureSourceManagerMac(_w: ())
    private let screens = DesktopCaptureSourceManagerMac(_s: ())
    private var cameras: [CameraCaptureDevice] = []
    private var screenList: [DesktopCaptureSourceMac] = []
    private var windowList: [DesktopCaptureSourceMac] = []
    private var current: VideoSourceMac?
    private var reported: VideoSourceMac?
    private var reportedAvailability = false
    private var access: Access
    private var publish: ((Value) -> Void)?
    private var published: Value?
    private var started = false
    private let disposables = DisposableSet()
    private let visibility = ValuePromise<Bool>(false, ignoreRepeated: true)

    var updatePreviewSelection: ((DesktopCapturePreviewSelection?) -> Void)?

    public var selected: VideoSourceMac? {
        current
    }

    init(devices: DevicesContext, mode: VideoSourceMacMode) {
        self.devices = devices
        self.mode = mode
        var hasCameraAccess = false
        if #available(OSX 10.14, *) {
            hasCameraAccess = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        } else {
            hasCameraAccess = true
        }
        var sharing = false
        if mode == .screencast {
            screenList = screens.list()
            windowList = windows.list()
            sharing = requestScreenCaptureAccess()
        }
        access = Access(sharing: sharing, camera: hasCameraAccess)
        current = screenList.first(where: { $0.uniqueKey() == FastSettings.defaultScreenShare() }) ?? windowList.first(where: { $0.uniqueKey() == FastSettings.defaultScreenShare() })
    }

    deinit {
        disposables.dispose()
    }

    func start(_ update: @escaping (Value) -> Void) {
        publish = update
        published = nil
        guard !started else {
            push()
            return
        }
        started = true
        subscribe()
        push()
    }

    func stop() {
        publish = nil
    }

    func setVisible(_ visible: Bool) {
        visibility.set(visible)
    }

    private func subscribe() {
        if #available(OSX 10.14, *), mode == .video, AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            disposables.add((requestCameraPermission() |> deliverOnMainQueue).start(next: { [weak self] granted in
                guard let self else { return }
                self.access = Access(sharing: self.access.sharing, camera: granted)
                self.push()
            }))
        }
        switch mode {
        case .screencast:
            disposables.add((devices.signal |> deliverOnMainQueue).start(next: { [weak self] devices in
                self?.cameras = devices.camera.filter { !$0.isSuspended && $0.isConnected && $0.hasMediaType(.muxed) }.map { CameraCaptureDevice($0) }
                self?.checkSelected()
            }))
            disposables.add(((Signal<NoValue, NoError> { [weak self] subscriber in
                if let self {
                    self.screenList = self.screens.list()
                    self.windowList = self.windows.list()
                    self.checkSelected()
                }
                subscriber.putCompletion()
                return EmptyDisposable
            } |> then(.complete() |> suspendAwareDelay(2, queue: .mainQueue()))) |> restart).start())
        case .video:
            var first = true
            disposables.add((devices.signal |> deliverOnMainQueue).start(next: { [weak self] devices in
                guard let self else { return }
                self.cameras = devices.camera.filter { !$0.isSuspended && $0.isConnected && $0.hasMediaType(.video) }.map { CameraCaptureDevice($0) }
                if first {
                    first = false
                    self.current = self.cameras.first(where: { $0.uniqueKey() == FastSettings.defaultVideoShare() })
                }
                self.checkSelected()
            }))
        }
        disposables.add(((Signal<NoValue, NoError> { [weak self] subscriber in
            if let self {
                if #available(macOS 10.14, *) {
                    self.access = Access(sharing: screenCaptureAvailable(), camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
                } else {
                    self.access = Access(sharing: screenCaptureAvailable(), camera: true)
                }
                self.checkSelected()
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> then(.complete() |> suspendAwareDelay(5, queue: .mainQueue()))) |> restart).start())
    }

    private func checkSelected() {
        if let selected = current {
            let contains = windowList.contains(where: { $0.isEqual(selected) }) || screenList.contains(where: { $0.isEqual(selected) }) || cameras.contains(where: { $0.isEqual(selected) })
            if !contains {
                current = nil
            }
        }
        if current == nil {
            current = cameras.first ?? screenList.first ?? windowList.first
        }
        push()
    }

    private static func id(_ source: VideoSourceMac) -> String {
        (source is CameraCaptureDevice ? "camera:" : "desktop:") + source.uniqueKey()
    }

    private var sources: [VideoSourceMac] {
        cameras + screenList + windowList
    }

    private static func sourceRecords(_ sources: [VideoSourceMac]) -> Value {
        .list(sources.map { source in
            .record(["id": .string(id(source)), "title": .string(source.title())])
        })
    }

    private func push() {
        reportSelection()
        guard let publish else { return }
        let value: Value = .record([
            "ready": .bool(true),
            "cameras": Self.sourceRecords(cameras),
            "screens": Self.sourceRecords(screenList),
            "windows": Self.sourceRecords(windowList),
            "cameraAccess": .bool(access.camera),
            "sharingAccess": .bool(access.sharing),
            "selected": .string(current.map(DesktopCaptureListSession.id) ?? ""),
            "accent": colorComponents(ScreenCaptureUIHooks.shared.groupCallAccent()),
            "secondary": colorComponents(ScreenCaptureUIHooks.shared.groupCallSecondary()),
        ])
        guard value != published else { return }
        published = value
        publish(value)
    }

    private func reportSelection() {
        let available = current is CameraCaptureDevice ? access.camera : access.sharing
        if let current {
            guard reported?.isEqual(current) != true || available != reportedAvailability else { return }
            reported = current
            reportedAvailability = available
            let source: DesktopCapturePreviewSelection.Source
            if let camera = current as? CameraCaptureDevice {
                source = .camera(camera)
            } else if let desktop = current as? DesktopCaptureSourceMac {
                let manager = windowList.contains(where: { $0.isEqual(desktop) }) ? windows : screens
                source = .desktop(desktop, manager)
            } else {
                updatePreviewSelection?(nil)
                return
            }
            updatePreviewSelection?(.init(id: Self.id(current), source: source, available: available))
        } else if reported != nil {
            reported = nil
            updatePreviewSelection?(nil)
        }
    }

    func select(_ id: String) {
        guard let source = sources.first(where: { DesktopCaptureListSession.id($0) == id }) else { return }
        current = source
        if source is CameraCaptureDevice {
            FastSettings.setDefaultVideoShare(source.uniqueKey())
        } else {
            FastSettings.setDefaultScreenShare(source.uniqueKey())
        }
        push()
    }

    private func colorComponents(_ color: NSColor) -> Value {
        let c = color.usingColorSpace(.sRGB) ?? color
        return .list([c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { .double(Double($0)) })
    }

    func media(_ element: Element) -> LoomNativeControl? {
        let name = element.style.image
        guard element.kind == .media, name.hasPrefix("desktopCapture:") else { return nil }
        let id = String(name.dropFirst("desktopCapture:".count))
        if let camera = cameras.first(where: { DesktopCaptureListSession.id($0) == id }) {
            return DesktopCaptureCameraControl(camera, visibility: visibility.get())
        }
        if let source = screenList.first(where: { DesktopCaptureListSession.id($0) == id }) {
            return DesktopCaptureSourceControl(source, manager: screens, visibility: visibility.get())
        }
        if let source = windowList.first(where: { DesktopCaptureListSession.id($0) == id }) {
            return DesktopCaptureSourceControl(source, manager: windows, visibility: visibility.get())
        }
        return nil
    }
}

private final class DesktopCaptureHostView: View {
    var captureVisibilityChanged: ((Bool) -> Void)?
    private let backgroundView = View()
    private let shadowView = ShadowView()
    private let captionView: LoomView?
    private let visibility: Signal<Bool, NoError>
    private let visibilityDisposable = MetaDisposable()
    private var preview: NSView?
    private var windowVisible = false
    private var captureVisible = false

    init(title: String, visibility: Signal<Bool, NoError>) {
        self.visibility = visibility
        let frame = NSRect(x: 0, y: 0, width: 127, height: 82)
        captionView = Self.makeCaption(title: title, frame: frame)
        super.init(frame: frame)
        backgroundView.backgroundColor = NSColor.black.withAlphaComponent(0.9)
        shadowView.shadowBackground = .blackTransparent
        addSubview(backgroundView)
        addSubview(shadowView)
        if let captionView {
            addSubview(captionView)
        }
    }

    private static func makeCaption(title: String, frame: NSRect) -> LoomView? {
        let titleText = NSAttributedString.initialize(string: title, color: .white, font: .normal(.short))
        guard let layout = TextSystem.shapeAttributedText(titleText, maxWidth: 115, alignment: .natural, lineLimit: 1, truncation: .middle),
              let document = try? LoomScreenSource.bundled(id: "calls.desktopcapture.caption", bundle: .module).bundledDocument() else { return nil }
        let theme = LoomTheme.light
        let registry = LoomHostText(limit: 1)
        let generation = registry.register("caption", layout.withPaletteIdentity(theme.identity))
        let view = LoomView(document: document, theme: theme, initialState: [
            "caption": .list([.record(["text": .string(title), "host": .string("caption"), "gen": .int(Int(generation))])]),
        ], frame: frame, trust: .app, hostTextRegistry: registry)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        return view
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        visibilityDisposable.dispose()
    }

    func set(preview: NSView) {
        self.preview = preview
        addSubview(preview, positioned: .above, relativeTo: backgroundView)
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            visibilityDisposable.set(nil)
            windowVisible = false
            updateCaptureVisibility()
        } else {
            visibilityDisposable.set(visibility.start(next: { [weak self] visible in
                self?.windowVisible = visible
                self?.updateCaptureVisibility()
            }))
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        updateCaptureVisibility()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateCaptureVisibility()
    }

    private func updateCaptureVisibility() {
        let visible = window != nil && windowVisible && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
        guard visible != captureVisible else { return }
        captureVisible = visible
        captureVisibilityChanged?(visible)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        backgroundView.frame = bounds
        preview?.frame = bounds
        shadowView.frame = bounds
        captionView?.frame = bounds
    }
}

private final class DesktopCaptureSourceControl: LoomNativeControl {
    private let host: DesktopCaptureHostView
    private let scope: DesktopCaptureSourceScopeMac
    private weak var manager: DesktopCaptureSourceManagerMac?
    private let delay = MetaDisposable()
    var view: NSView { host }

    init(_ source: DesktopCaptureSourceMac, manager: DesktopCaptureSourceManagerMac, visibility: Signal<Bool, NoError>) {
        self.manager = manager
        self.scope = DesktopCaptureSourceScopeMac(source: source, data: DesktopCaptureSourceDataMac(size: CGSize(width: 135, height: 90).multipliedByScreenScale(), fps: 0.5, captureMouse: false))
        host = DesktopCaptureHostView(title: source.title(), visibility: visibility)
        host.set(preview: manager.create(forScope: scope))
        host.captureVisibilityChanged = { [weak self] visible in
            self?.update(visible)
        }
    }

    deinit {
        delay.dispose()
        manager?.stop(scope)
    }

    private func update(_ visible: Bool) {
        if visible {
            let scope = self.scope
            delay.set(delaySignal(0.03).start(completed: { [weak manager] in
                manager?.start(scope)
            }))
        } else {
            delay.set(nil)
            manager?.stop(scope)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}

private final class DesktopCaptureCameraControl: LoomNativeControl {
    private let host: DesktopCaptureHostView
    private let capture: DesktopCaptureCameraPreview
    private let delay = MetaDisposable()
    var view: NSView { host }

    init(_ camera: CameraCaptureDevice, visibility: Signal<Bool, NoError>) {
        host = DesktopCaptureHostView(title: camera.title(), visibility: visibility)
        capture = DesktopCaptureCameraPreview(camera, gravity: .resizeAspectFill)
        let preview = View()
        preview.layer = capture.layer
        host.set(preview: preview)
        host.captureVisibilityChanged = { [weak self] visible in
            self?.update(visible)
        }
    }

    deinit {
        delay.dispose()
        capture.setRunning(false)
    }

    private func update(_ visible: Bool) {
        if visible {
            delay.set(delaySignal(0.07).start(completed: { [weak capture] in
                capture?.setRunning(true)
            }))
        } else {
            delay.set(nil)
            capture.setRunning(false)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}
