import AVFoundation
import AppKit
import IsolatedXPC
import LocalAuthentication
import MapKit
import Metal
@_exported import PlatformColorMac
import PlatformFormulaMac
import PlatformMacSystem
@_exported import PlatformServices

@objc(TGPlatformMac)
public final class MacPlatform: NSObject, PlatformServicing, PlatformServicesProvider {
    private let macWorkspace = MacWorkspace()
    private let feedback = MacFeedback()
    private let macApplication = MacApplication()
    private let isolatedBackend = XPCIsolatedBackend()
    private let isolatedLock = NSLock()
    private var isolatedServices: [String: IsolatedService] = [:]
    public var workspace: PlatformWorkspace { macWorkspace }
    public var accessibility: PlatformAccessibility { macWorkspace }
    public var pasteboard: PlatformPasteboard { MacPasteboard.general }
    public let screens: PlatformScreens = MacScreens()
    public var cursor: PlatformCursor { feedback }
    public var haptics: PlatformHaptics { feedback }
    public var sounds: PlatformSounds { feedback }
    public let audio: PlatformAudio = MacAudio()
    public let callSound: PlatformCallSound = MacCallSound()
    public func sampleVideoLayer(_ nativeLayer: AnyObject) -> PlatformSampleVideoLayer? {
        (nativeLayer as? AVSampleBufferDisplayLayer).map { MacSampleVideoLayer($0) }
    }
    public let notifications: PlatformNotifications = MacNotifications()
    public let filePanels: PlatformFilePanels = MacFilePanels()
    public var filePreviews: PlatformFilePreviews? { MacFilePreviews.shared }
    public let sharing: PlatformSharing = MacSharing()
    public let mediaControls: PlatformMediaControls = MacMediaControls()
    public let capturePermissions: PlatformCapturePermissions = MacCapturePermissions()
    public let captureProtection: PlatformCaptureProtection = MacCaptureProtection()
    public let captureDevices: PlatformCaptureDevices = MacCaptureDevices()
    public let location: PlatformLocation = MacLocation()
    public let userVerification: PlatformUserVerification = MacUserVerification()
    public let secrets: PlatformSecrets = MacSecrets()
    public let verifiedSecrets: PlatformVerifiedSecrets = MacVerifiedSecrets()
    public let modelPreview: PlatformModelPreview? = MacModelPreview()
    public let processUsage: PlatformProcessUsage = MacProcessUsage()
    public let codeSigning: PlatformCodeSigning = MacCodeSigning()
    public let blockCipher: PlatformBlockCipher? = MacBlockCipher()
    public var application: PlatformApplication { macApplication }
    public var input: PlatformInput { macApplication }
    public let glass: PlatformGlassFactory = MacGlassFactory()
    public let fonts: PlatformFonts = MacFonts()
    public let formulaFonts: PlatformFormulaFonts = MacFormulaFonts.shared
    public let textStyles: PlatformTextStyles = MacTextStyles()
    public let geocoder: PlatformGeocoder = MacGeocoder()
    public let passkeys: PlatformPasskeys = MacPasskeys()
    public let store: PlatformStore? = MacStore()
    public let network: PlatformNetwork = MacNetwork()
    public let power: PlatformPower = MacPower()
    public let memoryPressure: PlatformMemoryPressure = MacMemoryPressure()
    public let searchIndex: PlatformSearchIndex = MacSearchIndex()
    public let webViews: PlatformWebViews? = MacWebViews()
    public var biometricsAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }
    public let compositor: PlatformCompositor = MacCompositor()
    public let pictures: PlatformPictures = MacPictures()

    public func shaderLibraryContains(_ functionName: String, in bundle: Bundle) -> Bool {
        guard let library = try? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(bundle: bundle) else { return false }
        return library.functionNames.contains(functionName)
    }

    public func makeExternalVideoPlayer() -> PlatformExternalVideoPlayer? { MacExternalVideoPlayer() }
    public func makeMapView(accessibilityLabel: String) -> PlatformMapView? { LocationPickerMap(accessibilityLabel: accessibilityLabel) }
    public func makeWidgetStage(content: AnyObject, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) -> PlatformWidgetStage? {
        guard let content = content as? PlatformHost else { return nil }
        return MacWidgetStage(content: content, origin: origin, canvasSize: canvasSize, scale: scale)
    }
    public func makePreviewMap(showsPitchControl: Bool) -> PlatformPreviewMap? { LocationPreviewMap(showsPitchControl: showsPitchControl) }
    public func makeAACEncoder(_ configuration: PlatformAACEncoderConfiguration) -> PlatformAACEncoder? { MacAACEncoder(configuration: configuration) }
    public func makeH264Encoder(_ configuration: PlatformH264EncoderConfiguration) -> PlatformH264Encoder? { MacH264Encoder(configuration: configuration) }
    public let videoMedia: PlatformVideoMedia? = MacVideoMedia()
    public func makeVideoEncoder(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? { MacVideoEncoder(configuration) }
    public func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { MacVideoFileExport(request) }
    public func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { MacVideoEditSession(url: url) }

    public func paymentPage(_ setup: PlatformPaymentPageSetup) -> PlatformPaymentPage? { PaymentWebControl(setup) }

    public func pasteboard(named name: String) -> PlatformPasteboard {
        return MacPasteboard(NSPasteboard(name: NSPasteboard.Name(name)))
    }

    public func isolatedService(_ helper: IsolatedHelper) -> IsolatedService {
        isolatedLock.withLock {
            if let service = isolatedServices[helper.name] { return service }
            let service = IsolatedTransport(helper: helper, backend: isolatedBackend, frameSurface: XPCFrameSurface.self)
            isolatedServices[helper.name] = service
            return service
        }
    }

    public func webHost(_ embed: PlatformWebEmbed) -> PlatformHost? { InstantPageWebEmbed(embed).webView }

    private static let distanceFormatter: MKDistanceFormatter = { let formatter = MKDistanceFormatter(); formatter.unitStyle = .full; return formatter }()
    public func distanceString(meters: Double) -> String { MacPlatform.distanceFormatter.string(fromDistance: meters) }

    public let mediaFiles: PlatformMediaFiles = MacMediaFiles()
    public let videoMessageMovies: PlatformVideoMessageMovies? = MacVideoMessageMovies()
    public let sampleBuffers: (any PlatformSampleBuffers)? = MacSampleBuffers()
    public func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? {
        MacSampleSynchronizer(videoDisplay: videoDisplay)
    }
    public func cameraVideoRecorder(queue: DispatchQueue) -> PlatformCameraVideoRecorder? { MacStoryCameraRecorder(queue: queue) }
    public func makeStoryCamera() -> PlatformStoryCamera? { MacStoryCamera(captureDevices: captureDevices) }
    public let mediaEditing: PlatformMediaEditing? = MacMediaEditing()
    public func makeMediaPlayer() -> PlatformMediaPlayer? { MacMediaPlayer() }
    public func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer? { MacLoopingVideoPlayer(url: url, range: range) }
    public func displayClock(display: UInt32?, frame: @escaping (Double) -> Void) -> PlatformDisplayClock? { MacDisplayClock(display: display, frame: frame) }

    public static func makePlatformServices() -> PlatformServicing {
        return MacPlatform()
    }

    public static func install() {
        Platform.install(MacPlatform())
    }
}

func nativeHost<T: PlatformHost>(_ host: PlatformHost?) -> T? { host as? T }

public protocol MacSnapshotWindow: PlatformWindow {
    var frame: CGRect { get }
}

extension NSWindow: @retroactive PlatformWindow, MacSnapshotWindow {
    public var visibleScreenFrame: CGRect? { screen?.visibleFrame }
    public var contentHost: PlatformHost? { contentView }
    public var isExposed: Bool { isVisible && occlusionState.contains(.visible) }
    public var hasSheet: Bool { attachedSheet != nil }
    public var titlebarButtonFrames: [CGRect] {
        [ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { kind in
            guard let button = standardWindowButton(kind), !button.isHidden else { return nil }
            return button.superview?.convert(button.frame, to: nil)
        }
    }
    public var isFullScreen: Bool { styleMask.contains(.fullScreen) }
    public func setTitle(_ title: String) {
        self.title = title
        setAccessibilityTitle(title)
    }
    public func replaceEditedText(of field: AnyObject, with text: String) {
        guard let editor = firstResponder as? NSTextView, (editor.delegate as AnyObject?) === field, editor.string != text else { return }
        editor.string = text
        editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
    }
    public func hasFocus(in host: PlatformHost) -> Bool {
        (firstResponder as? PlatformHost)?.isWithin(host) == true
    }
    public var pointerLocation: CGPoint { mouseLocationOutsideOfEventStream }
    public func host(at point: CGPoint) -> PlatformHost? { contentView?.hitTest(point) }
    public func observeFocus(_ changed: @escaping () -> Void) -> PlatformObservation {
        let observation = observe(\.firstResponder, options: [.new]) { _, _ in changed() }
        return PlatformBlockObservation(observation.invalidate)
    }
    @discardableResult public func setCaptureExclusion(_ rect: CGRect?) -> Bool { MacSystem.setCaptureExclusion(rect ?? .null, windowNumber: windowNumber) }
    public func deliverScroll(_ event: PlatformInputEvent, at screenPoint: CGPoint) {
        guard let event = event as? NSEvent else { return }
        if let copy = event.cgEvent?.copy() {
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowNumber))
            copy.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowNumber))
            if let forwarded = NSEvent(cgEvent: copy), forwarded.window === self { return sendEvent(forwarded) }
        }
        let point = convertPoint(fromScreen: screenPoint)
        (contentView?.superview?.hitTest(point) ?? contentView?.hitTest(point))?.scrollWheel(with: event)
    }
}

public protocol MacSnapshotHost: PlatformHost {
    var layer: CALayer? { get }
    var alphaValue: CGFloat { get set }
    var snapshotScale: CGFloat { get }
    func attachSnapshotLayer(_ layer: CALayer)
    func hideSnapshotChildren()
    func transitionImage<Host>(capture: (Host, CGRect) -> CGImage?, fallback: (Host) -> CGImage?,
                                            prepareFallback: (() -> Void)?) -> CGImage?
}

extension NSScrollView: @retroactive PlatformScrollBoundary {}

extension NSView: @retroactive PlatformHost, @retroactive PlatformBoundsSource, MacSnapshotHost, MacInspectedHost {
    public var snapshotScale: CGFloat { window?.backingScaleFactor ?? 2 }
    public func attachSnapshotLayer(_ overlay: CALayer) {
        wantsLayer = true
        layer?.addSublayer(overlay)
    }
    public func hideSnapshotChildren() { subviews.forEach { $0.isHidden = true } }
    public func transitionImage<Host>(capture: (Host, CGRect) -> CGImage?, fallback: (Host) -> CGImage?,
                                            prepareFallback: (() -> Void)?) -> CGImage? {
        guard let host = self as? Host, !self.bounds.isEmpty else { return nil }
        layoutSubtreeIfNeeded()
        displayIfNeeded()
        let rect = self.bounds
        guard rect.width > 0, rect.height > 0 else { return nil }
        let image: CGImage
        if let captured = capture(host, rect) {
            image = captured
        } else {
            prepareFallback?()
            guard let cached = fallback(host) else { return nil }
            image = cached
        }
        guard let radius = layer?.cornerRadius, radius > 0 else { return image }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let corner = radius * CGFloat(image.width) / rect.width
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: corner, cornerHeight: corner, transform: nil))
        context.clip()
        context.draw(image, in: bounds)
        return context.makeImage()
    }

    public var hostWindow: PlatformWindow? { window }
    public func host(at point: CGPoint) -> PlatformHost? { hitTest(point) }
    public func deliver(_ event: PlatformInputEvent) {
        guard let event = event as? NSEvent else { return }
        switch event.type {
        case .leftMouseDown: mouseDown(with: event)
        case .leftMouseDragged: mouseDragged(with: event)
        case .leftMouseUp: mouseUp(with: event)
        case .mouseMoved: mouseMoved(with: event)
        case .mouseExited: mouseExited(with: event)
        case .scrollWheel: scrollWheel(with: event)
        case .pressure: pressureChange(with: event)
        case .magnify: magnify(with: event)
        case .smartMagnify: smartMagnify(with: event)
        case .keyDown: keyDown(with: event)
        default: break
        }
    }
    public var exposedBounds: CGRect { visibleRect }
    public var isConcealed: Bool { isHiddenOrHasHiddenAncestor }
    public func isWithin(_ ancestor: PlatformHost) -> Bool { nativeHost(ancestor).map(isDescendant(of:)) ?? false }
    public var parentHost: PlatformHost? { superview }
    public var subhosts: [PlatformHost] { subviews }
    public var compositingSurface: PlatformSurface? { layer }
    public func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { convert(point, to: nativeHost(target)) }
    public func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { convert(point, from: nativeHost(source)) }
    public func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { convert(rect, to: nativeHost(target)) }
    public func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { convert(rect, from: nativeHost(source)) }
    public func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {
        if let sibling { nativeHost(slot).map { addSubview($0, positioned: .below, relativeTo: nativeHost(sibling)) } }
        else { nativeHost(slot).map(addSubview) }
    }
    public func observeOwnBounds(_ changed: @escaping () -> Void) -> PlatformObservation {
        postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        let token = center.addObserver(forName: Self.boundsDidChangeNotification, object: self, queue: nil) { _ in changed() }
        return PlatformBlockObservation { center.removeObserver(token) }
    }
    public func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation {
        let observation = observe(\.window, options: [.new]) { host, _ in changed(host.hostWindow) }
        return PlatformBlockObservation(observation.invalidate)
    }
    public func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation {
        let center = NotificationCenter.default, clip = enclosingScrollView?.contentView
        let hosts = [self, superview, clip === superview ? nil : clip].compactMap { $0 }
        clip?.postsBoundsChangedNotifications = true
        hosts.forEach { $0.postsFrameChangedNotifications = true }
        let sources = hosts.map { (Self.frameDidChangeNotification, $0) } + (clip.map { [(Self.boundsDidChangeNotification, $0)] } ?? [])
        let tokens = sources.map { name, host in center.addObserver(forName: name, object: host, queue: .main) { _ in changed() } }
        return PlatformBlockObservation { tokens.forEach(center.removeObserver) }
    }
}

public extension NSEdgeInsets {
    init(left: CGFloat = 0, right: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0) {
        self.init(top: top, left: left, bottom: bottom, right: right)
    }
}
