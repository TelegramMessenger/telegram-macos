import Foundation

public protocol PlatformServicing: AnyObject {
    var workspace: PlatformWorkspace { get }
    var accessibility: PlatformAccessibility { get }
    var pasteboard: PlatformPasteboard { get }
    var screens: PlatformScreens { get }
    var cursor: PlatformCursor { get }
    var haptics: PlatformHaptics { get }
    var sounds: PlatformSounds { get }
    var audio: PlatformAudio { get }
    func sampleVideoLayer(_ nativeLayer: AnyObject) -> PlatformSampleVideoLayer?
    var speech: PlatformSpeech { get }
    var callSound: PlatformCallSound { get }
    var notifications: PlatformNotifications { get }
    var mapSnapshots: PlatformMapSnapshots { get }
    func makeMapView(accessibilityLabel: String) -> PlatformMapView?
    func makeWidgetStage(content: AnyObject, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) -> PlatformWidgetStage?
    func makeRemoteWidgetHost(width: CGFloat) -> PlatformRemoteWidgetHost?
    func makePreviewMap(showsPitchControl: Bool, showsBuildings: Bool) -> PlatformPreviewMap?
    var filePanels: PlatformFilePanels { get }
    var filePreviews: PlatformFilePreviews? { get }
    func makeExternalVideoPlayer() -> PlatformExternalVideoPlayer?
    func makeAACEncoder(_ configuration: PlatformAACEncoderConfiguration) -> PlatformAACEncoder?
    func makeH264Encoder(_ configuration: PlatformH264EncoderConfiguration) -> PlatformH264Encoder?
    var videoMedia: PlatformVideoMedia? { get }
    func makeVideoEncoder(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder?
    func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport?
    func makeVideoEditSession(url: URL) -> PlatformVideoEditSession?
    var sharing: PlatformSharing { get }
    var mediaControls: PlatformMediaControls { get }
    var mediaFiles: PlatformMediaFiles? { get }
    var capturePermissions: PlatformCapturePermissions { get }
    var captureProtection: PlatformCaptureProtection { get }
    var screenSharing: PlatformScreenSharing? { get }
    var captureDevices: PlatformCaptureDevices { get }
    func makeCameraSession(uniqueID: String) -> PlatformCameraSession?
    var location: PlatformLocation { get }
    var userVerification: PlatformUserVerification { get }
    var application: PlatformApplication { get }
    var input: PlatformInput { get }
    var glass: PlatformGlassFactory { get }
    var videoMessageMovies: PlatformVideoMessageMovies? { get }
    func cameraVideoRecorder(queue: DispatchQueue) -> PlatformCameraVideoRecorder?
    func makeStoryCamera() -> PlatformStoryCamera?
    var mediaEditing: PlatformMediaEditing? { get }
    func makeMediaPlayer() -> PlatformMediaPlayer?
    func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer?
    var fonts: PlatformFonts { get }
    var formulaFonts: PlatformFormulaFonts { get }
    var textStyles: PlatformTextStyles { get }
    var compositor: PlatformCompositor { get }
    var pictures: PlatformPictures { get }
    func tiffData(_ nativeImage: AnyObject) -> Data?
    func image(_ nativeImage: AnyObject) -> PlatformImage?
    func jpegData(_ nativeImage: AnyObject, quality: Float) -> Data?
    func jpegData(_ nativeImage: AnyObject, quality: Float, preservingColorProfile: Bool) -> Data?
    func jpegData(_ nativeImage: AnyObject, quality: Double, maximumPixelSize: Int?) -> Data?
    func pngData(_ nativeImage: AnyObject) -> Data?
    func imageData(_ nativeImage: AnyObject, typeIdentifier: String) -> Data?
    func nativeImage(_ image: PlatformImage) -> AnyObject?
    func pasteboard(named name: String) -> PlatformPasteboard
    func isolatedService(_ helper: IsolatedHelper) -> IsolatedService
    func webEmbed(_ embed: PlatformWebEmbed) -> PlatformWebEmbedPage?
    func distanceString(meters: Double, locale: Locale) -> String
    func multiplyColors(of nativeBitmap: AnyObject, by matrix: PlatformColorMatrix) -> Bool
    func makeVideoTransfer() -> PlatformVideoTransfer?
    func makeVideoFramePool() -> PlatformVideoFramePool?
    func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)?
    var sampleBuffers: (any PlatformSampleBuffers)? { get }
    func mapChroma8(from source: AnyObject, to target: AnyObject, table: [UInt8]) -> Bool
    func averageColor(of nativeImage: AnyObject, in space: PlatformColorSpace) -> PlatformColor?
    func pdf(of text: NSAttributedString, layout: PlatformPDFLayout) -> Data?
    var geocoder: PlatformGeocoder { get }
    var biometricsAvailable: Bool { get }
    var passkeys: PlatformPasskeys { get }
    var store: PlatformStore? { get }
    var network: PlatformNetwork { get }
    var systemProxy: PlatformSystemProxy { get }
    var power: PlatformPower { get }
    var memoryPressure: PlatformMemoryPressure { get }
    var searchIndex: PlatformSearchIndex { get }
    var webViews: PlatformWebViews? { get }

    func paymentPage(_ setup: PlatformPaymentPageSetup) -> PlatformPaymentPage?
    var languageRecognition: PlatformLanguageRecognition { get }
    var qrCodes: PlatformQRCodeReading { get }
    var secrets: PlatformSecrets { get }
    var verifiedSecrets: PlatformVerifiedSecrets { get }
    var processUsage: PlatformProcessUsage { get }
    var modelPreview: PlatformModelPreview? { get }
    var codeSigning: PlatformCodeSigning { get }
    var blockCipher: PlatformBlockCipher? { get }
}

public extension PlatformServicing {
    var systemProxy: PlatformSystemProxy { Platform.installedSystemProxy ?? NoopSystemProxy() }
    func pdf(of text: NSAttributedString, layout: PlatformPDFLayout) -> Data? {
        PortablePDF.document(of: text, layout: layout, fonts: fonts, files: regularFiles)
    }
    func nativeImage(_ image: PlatformImage) -> AnyObject? { nil }
    func nativeImage<Native: AnyObject>(_ image: PlatformImage, as type: Native.Type) -> Native? { nativeImage(image) as? Native }
    func isolatedService(_ helper: IsolatedHelper) -> IsolatedService { UnavailableIsolatedService() }
    func webEmbed(_ embed: PlatformWebEmbed) -> PlatformWebEmbedPage? { webViews.flatMap { WebViewEmbedPage(embed, $0) } }
    func multiplyColors(of nativeBitmap: AnyObject, by matrix: PlatformColorMatrix) -> Bool { false }
    func makeVideoTransfer() -> PlatformVideoTransfer? { nil }
    func makeVideoFramePool() -> PlatformVideoFramePool? { nil }
    func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? { nil }
    var sampleBuffers: (any PlatformSampleBuffers)? { nil }
    func mapChroma8(from source: AnyObject, to target: AnyObject, table: [UInt8]) -> Bool { false }
    var geocoder: PlatformGeocoder { UnavailableGeocoder() }
    var mediaFiles: PlatformMediaFiles? { nil }
    var pictures: PlatformPictures { HeadlessPictures() }
    var audio: PlatformAudio { Platform.installedAudio ?? UnavailableAudio() }
    var callSound: PlatformCallSound { UnavailableCallSound() }
    func sampleVideoLayer(_ nativeLayer: AnyObject) -> PlatformSampleVideoLayer? { nil }
    var biometricsAvailable: Bool { false }
    var filePreviews: PlatformFilePreviews? { nil }
    func makeExternalVideoPlayer() -> PlatformExternalVideoPlayer? { nil }
    func makeWidgetStage(content: AnyObject, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) -> PlatformWidgetStage? { nil }
    func makeRemoteWidgetHost(width: CGFloat) -> PlatformRemoteWidgetHost? { nil }
    func makeAACEncoder(_ configuration: PlatformAACEncoderConfiguration) -> PlatformAACEncoder? { nil }
    func makeH264Encoder(_ configuration: PlatformH264EncoderConfiguration) -> PlatformH264Encoder? { nil }
    var videoMedia: PlatformVideoMedia? { nil }
    func makeVideoEncoder(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? { nil }
    func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { nil }
    func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { nil }
    var passkeys: PlatformPasskeys { UnavailablePasskeys() }
    var store: PlatformStore? { nil }
    var network: PlatformNetwork { UnknownNetwork() }
    var power: PlatformPower { UnknownPower() }
    var memoryPressure: PlatformMemoryPressure { UnknownMemoryPressure() }
    var searchIndex: PlatformSearchIndex { UnavailableSearchIndex() }
    var processUsage: PlatformProcessUsage { UnknownProcessUsage() }
    var captureProtection: PlatformCaptureProtection { UnavailableCaptureProtection() }
    var screenSharing: PlatformScreenSharing? { nil }
    var webViews: PlatformWebViews? { nil }

    var codeSigning: PlatformCodeSigning { Platform.installedCodeSigning ?? UnsignedCode() }
    var blockCipher: PlatformBlockCipher? { nil }
    func paymentPage(_ setup: PlatformPaymentPageSetup) -> PlatformPaymentPage? { webViews.flatMap { WebViewPaymentPage(setup, $0) } }
    var captureDevices: PlatformCaptureDevices { HeadlessCaptureDevices() }
    func makeCameraSession(uniqueID: String) -> PlatformCameraSession? { nil }
    func distanceString(meters: Double) -> String { distanceString(meters: meters, locale: SystemLanguage.formats) }
    func distanceString(meters: Double, locale: Locale) -> String {
        #if canImport(ObjectiveC)
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        (formatter.unitStyle, formatter.unitOptions, formatter.numberFormatter.maximumSignificantDigits) = (.long, .naturalScale, 2)
        return formatter.string(from: Measurement(value: meters, unit: UnitLength.meters))
        #elseif os(Linux) || os(Android) || os(Windows)
        return PlatformDistance(meters: meters, locale: locale)?.formatted ?? ""
        #else
        return meters < 995 ? String(format: "%.0f m", meters) : String(format: meters < 9950 ? "%.1f km" : "%.0f km", meters / 1000)
        #endif
    }
    var videoMessageMovies: PlatformVideoMessageMovies? { nil }
    func cameraVideoRecorder(queue: DispatchQueue) -> PlatformCameraVideoRecorder? { nil }
    func makeStoryCamera() -> PlatformStoryCamera? { nil }
    var mediaEditing: PlatformMediaEditing? { nil }
    func makeMediaPlayer() -> PlatformMediaPlayer? { nil }
    func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer? { nil }
    var modelPreview: PlatformModelPreview? { Platform.modelPreview }
}

public protocol PlatformServicesProvider: AnyObject {
    static func makePlatformServices() -> PlatformServicing
}

public enum Platform {
    public static let providerClassNames = ["TGPlatformMac"]

    public static let accessibilityTreeChanged = Notification.Name("NativeAccessibilityDidChange")
    public static var accessibilityTreeEnabled = true {
        didSet {
            if oldValue != accessibilityTreeEnabled { NotificationCenter.default.post(name: accessibilityTreeChanged, object: nil) }
        }
    }
    private static let lock = NSLock()
    private static var installed: PlatformServicing?
    private static var output: PlatformAudio?
    private static var proxy: PlatformSystemProxy?
    private static var signing: PlatformCodeSigning?

    public static var current: PlatformServicing {
        lock.withLock {
            if let installed { return installed }
            let found = linkedProvider?.makePlatformServices() ?? HeadlessPlatform()
            installed = found
            return found
        }
    }

    public static var isHeadless: Bool { current is HeadlessPlatform }

    #if os(Android)
    public static var hasBackButton = true
    #else
    public static var hasBackButton = false
    #endif

    static var linkedProvider: PlatformServicesProvider.Type? {
        #if canImport(ObjectiveC)
        return providerClassNames.lazy.compactMap { NSClassFromString($0) as? PlatformServicesProvider.Type }.first
        #else
        return nil
        #endif
    }

    public static func headless(windows: HeadlessWindows = HeadlessWindows(),
                                isolatedHelpers: IsolatedBackend = HeadlessIsolatedHelpers(),
                                speech: PlatformSpeech = HeadlessSpeech(),
                                webViews: PlatformWebViews? = nil,
                                workspace: PlatformWorkspace? = nil, pasteboard: PlatformPasteboard? = nil, screens: PlatformScreens? = nil,
                                notifications: PlatformNotifications? = nil, mapSnapshots: PlatformMapSnapshots? = nil, filePanels: PlatformFilePanels? = nil,
                                appearance: PlatformAppearanceSource? = nil, input: PlatformInput? = nil, network: PlatformNetwork? = nil, passkeys: PlatformPasskeys? = nil,
                                location: PlatformLocation = HeadlessLocation(),
                                capturePermissions: PlatformCapturePermissions = HeadlessCapturePermissions(), captureDevices: PlatformCaptureDevices = HeadlessCaptureDevices(),
                                cameraSession: ((String, PlatformCapturePermissions) -> PlatformCameraSession?)? = nil, videoSamples: PlatformVideoSamples? = nil, fonts: PlatformFonts? = nil,
                                audio: PlatformAudio? = nil, mediaControls: PlatformMediaControls = MemoryMediaControls(), videoMedia: PlatformVideoMedia? = nil,
                                videoEncoder: ((PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder?)? = nil,
                                geocoder: PlatformGeocoder? = nil, sharing: PlatformSharing? = nil,
                                captureProtection: PlatformCaptureProtection? = nil, callSound: PlatformCallSound? = nil, codeSigning: PlatformCodeSigning? = nil,
                                modelPreview: PlatformModelPreview? = nil, screenSharing: PlatformScreenSharing? = nil, films: PlatformFilms? = nil,
                                systemProxy: PlatformSystemProxy? = nil, accessibility: PlatformAccessibility? = nil) -> PlatformServicing {
        HeadlessPlatform(windows: windows, isolatedHelpers: isolatedHelpers, speech: speech, webViews: webViews, workspace: workspace, pasteboard: pasteboard, screens: screens,
                         notifications: notifications, mapSnapshots: mapSnapshots, filePanels: filePanels, appearance: appearance, input: input, network: network, passkeys: passkeys, location: location,
                         capturePermissions: capturePermissions, captureDevices: captureDevices, cameraSession: cameraSession, videoSamples: videoSamples, fonts: fonts, audio: audio,
                         mediaControls: mediaControls, videoMedia: videoMedia, videoEncoder: videoEncoder,
                         geocoder: geocoder, sharing: sharing, captureProtection: captureProtection, callSound: callSound, codeSigning: codeSigning, modelPreview: modelPreview, screenSharing: screenSharing, films: films, systemProxy: systemProxy, accessibility: accessibility)
    }

    public static func install(_ services: PlatformServicing) {
        lock.withLock { installed = services }
    }

    @discardableResult
    public static func installAudio(_ audio: PlatformAudio?) -> Bool {
        lock.withLock { output = audio }
        return audio.map { current.audio === $0 } ?? true
    }

    static var installedAudio: PlatformAudio? { lock.withLock { output } }

    @discardableResult
    public static func installSystemProxy(_ systemProxy: PlatformSystemProxy?) -> Bool {
        lock.withLock { proxy = systemProxy }
        guard let systemProxy else { return true }
        let active = current.systemProxy
        if type(of: systemProxy) is AnyClass {
            return (active as AnyObject) === (systemProxy as AnyObject)
        }
        return type(of: active) == type(of: systemProxy)
    }

    static var installedSystemProxy: PlatformSystemProxy? { lock.withLock { proxy } }

    @discardableResult
    public static func installCodeSigning(_ codeSigning: PlatformCodeSigning?) -> Bool {
        lock.withLock { signing = codeSigning }
        return codeSigning.map { current.codeSigning === $0 } ?? true
    }

    static var installedCodeSigning: PlatformCodeSigning? { lock.withLock { signing } }
}

public protocol PlatformObservation: AnyObject {
    func cancel()
}

public final class PlatformBlockObservation: PlatformObservation {
    package static func scheduleOnBackgroundQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> PlatformObservation {
        let work = DispatchWorkItem(block: action)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        return PlatformBlockObservation { work.cancel() }
    }

    private let lock = NSLock()
    private var onCancel: (() -> Void)?

    public init(_ onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
    }

    deinit { cancel() }
    public func cancel() {
        lock.withLock {
            defer { onCancel = nil }
            return onCancel
        }?()
    }
}

public extension NotificationCenter {
    func observe(_ names: [Notification.Name], object: AnyObject? = nil, _ handler: @escaping () -> Void) -> PlatformObservation {
        let isLimited = object != nil
        let tokens = names.map {
            addObserver(forName: $0, object: nil, queue: nil) { [weak object] notification in
                guard !isLimited || object.map({ $0 === notification.object as AnyObject }) == true else { return }
                handler()
            }
        }
        return PlatformBlockObservation { for token in tokens { self.removeObserver(token) } }
    }
}

public protocol PlatformWindow: AnyObject {
    var frame: CGRect { get }
    var isKeyWindow: Bool { get }
    var canBecomeKey: Bool { get }
    var windowNumber: Int { get }
    var backingScaleFactor: CGFloat { get }
    var visibleScreenFrame: CGRect? { get }
    func screenFrame(_ frame: CGRect) -> CGRect
    var contentHost: PlatformHost? { get }
    func hasFocus(in host: PlatformHost) -> Bool
    func orderFrontRegardless()
    @discardableResult func setCaptureExclusion(_ rect: CGRect?) -> Bool
    func convertToScreen(_ rect: CGRect) -> CGRect
    func convertFromScreen(_ rect: CGRect) -> CGRect
    var pointerLocation: CGPoint { get }
    var isExposed: Bool { get }
    var hasSheet: Bool { get }
    var titlebarButtonFrames: [CGRect] { get }
    func host(at point: CGPoint) -> PlatformHost?
    func deliverScroll(_ event: PlatformInputEvent, at screenPoint: CGPoint)
    func observeFocus(_ changed: @escaping () -> Void) -> PlatformObservation
    func replaceEditedText(of field: AnyObject, with text: String)
    var isFullScreen: Bool { get }
    var isMovable: Bool { get set }
    func setTitle(_ title: String)
}

public extension PlatformWindow {
    var hasSheet: Bool { false }
    var titlebarButtonFrames: [CGRect] { [] }
    func deliverScroll(_ event: PlatformInputEvent, at screenPoint: CGPoint) {}
    func observeFocus(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func replaceEditedText(of field: AnyObject, with text: String) {}
    var isFullScreen: Bool { false }
    var isMovable: Bool { get { false } set {} }
    func screenFrame(_ frame: CGRect) -> CGRect { frame }
    var monitor: PlatformScreen? { Platform.current.screens.screen(for: screenFrame(frame)) ?? Platform.current.screens.main }
    func setTitle(_ title: String) {}
}

public extension PlatformHost {
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func host(at point: CGPoint) -> PlatformHost? { nil }
}

public protocol PlatformHost: AnyObject {
    var frame: CGRect { get set }
    var bounds: CGRect { get }
    var exposedBounds: CGRect { get }
    var isConcealed: Bool { get }
    var isFlipped: Bool { get }
    var hostWindow: PlatformWindow? { get }
    func isWithin(_ ancestor: PlatformHost) -> Bool
    var parentHost: PlatformHost? { get }
    var subhosts: [PlatformHost] { get }
    var compositingSurface: PlatformSurface? { get }
    var isHidden: Bool { get set }
    var alphaValue: CGFloat { get set }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?)
    func removeFromSuperview()
    func deliver(_ event: PlatformInputEvent)
    func host(at point: CGPoint) -> PlatformHost?
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation
}

public extension PlatformHost {
    var compositingSurface: PlatformSurface? { nil }
}
