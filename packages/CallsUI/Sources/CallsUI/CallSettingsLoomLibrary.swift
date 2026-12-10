import Cocoa
import AVFoundation
import CallCaptions
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramContext
import InputDataUI
import TelegramTheme
import SystemPermissions
import TelegramCallsCore
import LoomCore
import LoomTelegram
import LoomUI

public enum CallSettingsLoom {
    static func captionsLibraries(session: PCallSession?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.calls])
        libraries.implementSource("calls.captionState") { [weak session] _, _, update in
            guard let captions = session?.captions else {
                update(.null)
                return {}
            }
            let disposable = (combineLatest(captions.isAvailable, captions.state) |> deliverOnMainQueue).start(next: { available, state in
                update(.record(["available": .bool(available), "enabled": .bool(state.isEnabled)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("calls.setCaptions") { [weak session] args, _ in
            guard case let .bool(enabled)? = args.first else { return }
            session?.setLiveCaptionsEnabled(enabled)
        }
        return libraries
    }

    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("calls.devices") { _, call, update in
            guard let shared = sharedContext(call) else { return {} }
            let signal = combineLatest(voiceCallSettings(shared.accountManager), CallSettingsHooks.shared.devicesContext(shared).signal) |> deliverOnMainQueue
            let disposable = signal.start(next: { settings, devices in
                update(value(settings, devices))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("calls.setDevice") { args, call in
            guard args.count == 2, let shared = sharedContext(call) else { return }
            let id: String? = args[1].text.isEmpty ? nil : args[1].text
            let kind = args[0].text
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: shared.accountManager, { settings in
                switch kind {
                case "camera": return settings.withUpdatedCameraInputDeviceId(id)
                case "input": return settings.withUpdatedAudioInputDeviceId(id)
                case "output": return settings.withUpdatedAudioOutputDeviceId(id)
                default: return settings
                }
            }).start()
        }
        libraries.implementAction("calls.requestAccess") { _, _ in
            _ = combineLatest(requestCameraPermission(), requestMicrophonePermission()).start()
        }
        libraries.implementSource("calls.inputLevel") { args, call, update in
            update(.int(0))
            guard let deviceId = args.first?.asString, !deviceId.isEmpty, let shared = sharedContext(call) else { return {} }
            let listener = MicroListenerContext(devices: CallSettingsHooks.shared.devicesContext(shared), deviceUID: deviceId)
            var listening = true
            var last = 0
            listener.resume(onSpeaking: { value in
                guard listening else { return }
                let level = max(min(Int(36 * value), 36), 0)
                guard level != last else { return }
                last = level
                update(.int(level))
            }, always: true)
            return {
                listening = false
                listener.pause()
            }
        }
    }

    public static func levelBar(_ color: NSColor) -> CGImage {
        generateImage(NSMakeSize(4, 12), rotatedContext: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.round(size, 2)
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
        })!
    }

    public static let media: LoomNativeControlFactory = { element, _ in
        let source = element.style.image
        guard source.hasPrefix("camera:"), let device = AVCaptureDevice(uniqueID: String(source.dropFirst("camera:".count))) else { return nil }
        return CallSettingsPreviewControl(CameraPreviewView(device: device))
    }

    private static func sharedContext(_ call: LoomCall) -> (any SharedAccountContextProtocol)? {
        guard let view = call.origin as? NSView, let account = LoomScreenController.owner(of: view)?.account else { return nil }
        if let context = account as? any AccountContextProtocol { return context.sharedContext }
        return account as? any SharedAccountContextProtocol
    }

    private static let deviceShape = LoomShape.builder(["id", "title", "isConnected", "isSuspended"])

    private static func value(_ settings: VoiceCallSettings, _ devices: IODevices) -> Value {
        func capture(_ list: [AVCaptureDevice]) -> Value {
            .list(list.map { deviceShape.make(.string($0.uniqueID), .string($0.localizedName), .bool($0.isConnected), .bool($0.isSuspended)) })
        }
        return .record([
            "camera": capture(devices.camera),
            "input": capture(devices.audioInput),
            "output": .list(devices.audioOutput.map { .record(["id": .string($0.uniqueID), "title": .string($0.localizedName)]) }),
            "defaultCamera": AVCaptureDevice.default(for: .video).map { .string($0.uniqueID) } ?? .null,
            "defaultInput": AVCaptureDevice.default(for: .audio).map { .string($0.uniqueID) } ?? .null,
            "selected": .record([
                "camera": settings.cameraInputDeviceId.map(Value.string) ?? .null,
                "input": settings.audioInputDeviceId.map(Value.string) ?? .null,
                "output": settings.audioOutputDeviceId.map(Value.string) ?? .null,
            ]),
        ])
    }
}

public final class CallSettingsPreviewControl: LoomNativeControl {
    private let container: PreviewContainer
    public var view: NSView { container }

    public init(_ content: NSView) {
        container = PreviewContainer(content)
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        container.radius = element.style.cornerRadius
        (container.content as? CameraPreviewView)?.progress.progressColor = NSColor(cgColor: theme.color(nil, default: "text")) ?? .black
    }
}

private final class PreviewContainer: View {
    let content: NSView
    private let shape = CAShapeLayer()
    var radius: CGFloat = 0 {
        didSet { if radius != oldValue { needsLayout = true } }
    }

    init(_ content: NSView) {
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
        shape.disableActions()
        layer?.mask = shape
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        shape.frame = bounds
        let path = CGMutablePath()
        let maxx = bounds.width, maxy = bounds.height, midx = maxx / 2, midy = maxy / 2
        path.move(to: NSMakePoint(0, midy))
        path.addArc(tangent1End: NSMakePoint(0, 0), tangent2End: NSMakePoint(midx, 0), radius: 0)
        path.addArc(tangent1End: NSMakePoint(maxx, 0), tangent2End: NSMakePoint(maxx, midy), radius: 0)
        path.addArc(tangent1End: NSMakePoint(maxx, maxy), tangent2End: NSMakePoint(midx, maxy), radius: radius)
        path.addArc(tangent1End: NSMakePoint(0, maxy), tangent2End: NSMakePoint(0, midy), radius: radius)
        shape.path = path
    }
}

private final class CameraPreviewView: View {
    private let session = AVCaptureSession()
    private let captureLayer = AVCaptureVideoPreviewLayer()
    private let container = View()
    let progress = ProgressIndicator(frame: NSMakeRect(0, 0, 40, 40))

    init(device: AVCaptureDevice) {
        super.init(frame: .zero)
        if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        addSubview(progress)
        addSubview(container)
        container.layer?.addSublayer(captureLayer)
        captureLayer.session = session
        captureLayer.connection?.automaticallyAdjustsVideoMirroring = false
        captureLayer.connection?.isVideoMirrored = true
        captureLayer.videoGravity = .resizeAspectFill
        setAccessibilityElement(false)
        session.startRunning()
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        container.frame = bounds
        captureLayer.frame = container.bounds
        progress.center()
    }

    deinit {
        session.stopRunning()
    }
}
