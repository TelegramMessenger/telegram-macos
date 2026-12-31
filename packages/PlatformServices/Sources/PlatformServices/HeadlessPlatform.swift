import Foundation

final class HeadlessPlatform: PlatformServicing, PlatformVideoSamples {
    let workspace: PlatformWorkspace
    let mapSnapshots: PlatformMapSnapshots
    let accessibility: PlatformAccessibility
    let pasteboard: PlatformPasteboard
    let screens: PlatformScreens
    let fonts: PlatformFonts
    let formulaFonts: PlatformFormulaFonts = OpenTypeFormulaFonts()
    let cursor: PlatformCursor = HeadlessFeedback()
    let haptics: PlatformHaptics = HeadlessFeedback()
    let sounds: PlatformSounds = HeadlessFeedback()
    let notifications: PlatformNotifications
    let filePanels: PlatformFilePanels
    let sharing: PlatformSharing
    let mediaControls: PlatformMediaControls
    let capturePermissions: PlatformCapturePermissions
    let captureDevices: PlatformCaptureDevices
    private let cameraSession: ((String, PlatformCapturePermissions) -> PlatformCameraSession?)?
    let location: PlatformLocation
    let userVerification: PlatformUserVerification = HeadlessUserVerification()
    let application: PlatformApplication
    let input: PlatformInput
    let network: PlatformNetwork
    let passkeys: PlatformPasskeys
    let glass: PlatformGlassFactory = HeadlessGlass()
    let geocoder: PlatformGeocoder
    let captureProtection: PlatformCaptureProtection
    let screenSharing: PlatformScreenSharing?
    private let ownCodeSigning: PlatformCodeSigning?
    var codeSigning: PlatformCodeSigning { ownCodeSigning ?? Platform.installedCodeSigning ?? UnsignedCode() }
    let compositor: PlatformCompositor = HeadlessCompositor()
    let speech: PlatformSpeech
    private let ownAudio: PlatformAudio?
    var audio: PlatformAudio { ownAudio ?? Platform.installedAudio ?? UnavailableAudio() }
    private let ownSystemProxy: PlatformSystemProxy?
    var systemProxy: PlatformSystemProxy { ownSystemProxy ?? Platform.installedSystemProxy ?? NoopSystemProxy() }
    let callSound: PlatformCallSound
    let videoMedia: PlatformVideoMedia?
    private let films: PlatformFilms?
    private let ownModelPreview: PlatformModelPreview?
    var modelPreview: PlatformModelPreview? { ownModelPreview ?? Platform.modelPreview }
    let webViews: PlatformWebViews?
    private let lock = NSLock()
    private var named: [String: MemoryPasteboard] = [:]
    private let isolatedHelpers: IsolatedBackend
    private var isolatedServices: [String: [Set<IsolatedOperationID>: IsolatedService]] = [:]
    private let videoSamples: PlatformVideoSamples?
    private let videoEncoder: ((PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder?)?

    init(windows: HeadlessWindows = HeadlessWindows(), isolatedHelpers: IsolatedBackend = HeadlessIsolatedHelpers(), speech: PlatformSpeech = HeadlessSpeech(), webViews: PlatformWebViews? = nil,
         workspace: PlatformWorkspace? = nil, pasteboard: PlatformPasteboard? = nil, screens: PlatformScreens? = nil,
         notifications: PlatformNotifications? = nil, mapSnapshots: PlatformMapSnapshots? = nil, filePanels: PlatformFilePanels? = nil, appearance: PlatformAppearanceSource? = nil, input: PlatformInput? = nil,
         network: PlatformNetwork? = nil, passkeys: PlatformPasskeys? = nil, location: PlatformLocation = HeadlessLocation(),
         capturePermissions: PlatformCapturePermissions = HeadlessCapturePermissions(), captureDevices: PlatformCaptureDevices = HeadlessCaptureDevices(),
         cameraSession: ((String, PlatformCapturePermissions) -> PlatformCameraSession?)? = nil, videoSamples: PlatformVideoSamples? = nil, fonts: PlatformFonts? = nil, audio: PlatformAudio? = nil,
         mediaControls: PlatformMediaControls = MemoryMediaControls(), videoMedia: PlatformVideoMedia? = nil,
         videoEncoder: ((PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder?)? = nil,
         geocoder: PlatformGeocoder? = nil, sharing: PlatformSharing? = nil,
         captureProtection: PlatformCaptureProtection? = nil, callSound: PlatformCallSound? = nil, codeSigning: PlatformCodeSigning? = nil,
         modelPreview: PlatformModelPreview? = nil, screenSharing: PlatformScreenSharing? = nil, films: PlatformFilms? = nil,
         systemProxy: PlatformSystemProxy? = nil, accessibility: PlatformAccessibility? = nil) {
        self.accessibility = accessibility ?? HeadlessWorkspace()
        self.workspace = workspace ?? HeadlessWorkspace()
        self.pasteboard = pasteboard ?? MemoryPasteboard()
        self.screens = screens ?? HeadlessScreens()
        self.notifications = notifications ?? HeadlessNotifications()
        self.mapSnapshots = mapSnapshots ?? HeadlessMapSnapshots.shared
        self.filePanels = filePanels ?? HeadlessFilePanels()
        self.isolatedHelpers = isolatedHelpers
        self.capturePermissions = capturePermissions
        self.captureDevices = captureDevices
        self.cameraSession = cameraSession
        self.videoSamples = videoSamples
        self.mediaControls = mediaControls
        self.videoEncoder = videoEncoder
        self.speech = speech
        ownAudio = audio
        ownSystemProxy = systemProxy
        self.callSound = callSound ?? UnavailableCallSound()
        self.videoMedia = videoMedia ?? films?.makeVideoMedia(isolatedHelpers)
        self.films = films
        ownModelPreview = modelPreview
        self.webViews = webViews
        self.fonts = fonts ?? HeadlessFonts()
        self.geocoder = geocoder ?? UnavailableGeocoder()
        self.sharing = sharing ?? HeadlessFilePanels()
        self.captureProtection = captureProtection ?? UnavailableCaptureProtection()
        ownCodeSigning = codeSigning
        self.screenSharing = screenSharing
        let application = HeadlessApplication(windows: windows, appearance: appearance)
        self.application = application
        self.input = input ?? application
        self.network = network ?? UnknownNetwork()
        self.passkeys = passkeys ?? UnavailablePasskeys()
        self.location = location
    }

    func makeCameraSession(uniqueID: String) -> PlatformCameraSession? { cameraSession?(uniqueID, capturePermissions) }

    func makeVideoEncoder(_ configuration: PlatformVideoEncoderConfiguration) -> PlatformVideoEncoder? { videoEncoder?(configuration) }

    var mediaEditing: PlatformMediaEditing? { films?.mediaEditing }
    func makeMediaPlayer() -> PlatformMediaPlayer? { films?.makeMediaPlayer() }
    func makeLoopingVideoPlayer(url: URL, range: PlatformMediaRange?) -> PlatformLoopingVideoPlayer? { films?.makeLoopingVideoPlayer(url: url, range: range) }
    func makeVideoEditSession(url: URL) -> PlatformVideoEditSession? { films?.makeVideoEditSession(url: url) }
    func makeVideoFileExport(_ request: PlatformVideoFileExportRequest) -> PlatformVideoFileExport? { films?.makeVideoFileExport(request) }

    func makeVideoSample(pixelBuffer: AnyObject, position: PlatformSampleTime, duration: PlatformSampleTime) -> PlatformMediaSample? {
        videoSamples?.makeVideoSample(pixelBuffer: pixelBuffer, position: position, duration: duration)
    }

    var sampleBuffers: (any PlatformSampleBuffers)? { (videoSamples as? PlatformServicing)?.sampleBuffers }

    func makeSampleSynchronizer(videoDisplay: AnyObject?) -> (any PlatformSampleSynchronizer)? { (videoSamples as? PlatformServicing)?.makeSampleSynchronizer(videoDisplay: videoDisplay) }

    func sampleVideoLayer(_ nativeLayer: AnyObject) -> PlatformSampleVideoLayer? { (videoSamples as? PlatformServicing)?.sampleVideoLayer(nativeLayer) }


    func pasteboard(named name: String) -> PlatformPasteboard {
        lock.withLock {
            if let board = named[name] { return board }
            let board = MemoryPasteboard()
            named[name] = board
            return board
        }
    }

    func isolatedService(_ helper: IsolatedHelper) -> IsolatedService {
        let operations = Set(helper.operations.keys)
        return lock.withLock {
            if let service = isolatedServices[helper.name]?[operations] { return service }
            let service = IsolatedTransport(helper: helper, backend: isolatedHelpers)
            isolatedServices[helper.name, default: [:]][operations] = service
            return service
        }
    }
}

private final class HeadlessCompositor: PlatformCompositor {
    func begin(animated: Bool?) {}
    func afterAnimations(_ action: @escaping () -> Void) { action() }
    func commit() {}
    func flush() {}
    func openImplicit() {}
    func beforeCommit(_ body: @escaping () -> Void) { body() }
}

private final class HeadlessWorkspace: PlatformWorkspace, PlatformAccessibility {
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    var frontmostApplication: PlatformRunningApplication? { return nil }
    func open(_ url: URL) -> Bool { return false }
    func open(_ urls: [URL], withApplicationAt application: URL) {}
    func openFile(_ path: String) -> Bool { return false }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    let revealsFiles = false
    func activateFileViewerSelecting(_ urls: [URL]) {}
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { return nil }
    func urlForApplication(toOpen url: URL) -> URL? { return nil }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { return nil }
    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { return nil }
    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], CocoaError(.featureUnsupported)) }
    func markDownloaded(_ file: URL) {}
    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }

    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] { (header?.items ?? []) + children }
    func audit(_ root: AnyObject) -> [String] { [] }
    var reduceMotion: Bool { return false }
    var reduceTransparency: Bool { return false }
    let caretBlinkInterval: TimeInterval? = nil
    func announce(_ text: String) {}
    var voiceOverEnabled: Bool { return false }
    var switchControlEnabled: Bool { return false }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }
    func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }
}

open class MemoryPasteboard: PlatformPasteboard {
    private let lock = NSLock()
    private var items: [PlatformPasteboardType: Data] = [:]
    private var declared: [PlatformPasteboardType] = []
    private var urls: [URL] = []
    private var count = 0

    public init() {}

    public var changeCount: Int { lock.withLock { count } }
    public var types: [PlatformPasteboardType] { lock.withLock { declared } }
    public var hasString: Bool { data(forType: .string) != nil }
    open var canReadImage: Bool {
        availableType(from: [.png, .tiff, .pdf, PlatformPasteboardType("public.jpeg")]) != nil
    }
    public var filePaths: [String]? {
        lock.withLock { urls.isEmpty ? nil : urls.map(\.path) }
    }
    public var pasteboardItems: [PlatformPasteboardItem] {
        lock.withLock { PlatformPasteboardItem.items(types: declared, files: urls) }
    }

    public func declareTypes(_ types: [PlatformPasteboardType]) -> Int { replace(types, urls: []) }

    private func replace(_ types: [PlatformPasteboardType], urls: [URL]) -> Int {
        lock.withLock {
            self.urls = urls
            declared = types
            items = urls.first.map { [.fileURL: Data($0.absoluteString.utf8)] } ?? [:]
            count += 1
            return count
        }
    }

    public func addTypes(_ types: [PlatformPasteboardType]) -> Int {
        lock.withLock {
            for type in types where !declared.contains(type) { declared.append(type) }
            return count
        }
    }

    public func setData(_ data: Data?, forType type: PlatformPasteboardType) -> Bool {
        lock.withLock {
            if !declared.contains(type) { declared.append(type) }
            if type == .fileURL {
                urls = data.flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:)).map { [$0] } ?? []
            }
            items[type] = data
            return true
        }
    }

    public func string(forType type: PlatformPasteboardType) -> String? {
        data(forType: type).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func data(forType type: PlatformPasteboardType) -> Data? { lock.withLock { items[type] } }

    public func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        lock.withLock { types.first(where: declared.contains) }
    }

    public func writeFileURLs(_ urls: [URL]) -> Bool {
        _ = replace(urls.isEmpty ? [] : [.fileURL], urls: urls)
        return !urls.isEmpty
    }

    open func write(fileURLs: [URL], images: [PlatformImage]) -> Bool { writeFileURLs(fileURLs) }
    open func copyImage(_ image: PlatformImage) -> Bool { false }
}

private final class HeadlessScreens: PlatformScreens {
    var main: PlatformScreen? { return nil }
    var all: [PlatformScreen] { return [] }
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }
}

private final class HeadlessFeedback: PlatformCursor, PlatformHaptics, PlatformSounds {
    func set(_ shape: PlatformCursorShape) {}
    func push(_ shape: PlatformCursorShape) {}
    func pop() {}
    func hide() {}
    func unhide() {}
    func perform(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {}
    func isAudible(_ output: PlatformSoundOutput) -> Bool { false }
    func beep() {}
    func playSystemSound(contentsOf url: URL) -> Bool { return false }
    func sound(named name: String) -> PlatformSound? { return nil }
    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { return nil }
    func sound(data: Data) -> PlatformSound? { return nil }
}

private final class HeadlessNotifications: PlatformNotifications {
    var isSupported: Bool { return false }
    weak var delegate: PlatformNotificationsDelegate?
    func setCategories(_ categories: [PlatformNotificationCategory]) {}
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) { completion(false) }
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { completion(.unsupported) }
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) { completion(false) }
    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) { completion?(CocoaError(.featureUnsupported)) }
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion([]) }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion([]) }
    func removeDelivered(identifiers: [String]) {}
    func removePending(identifiers: [String]) {}
}

public final class HeadlessFilePanels: PlatformFilePanels, PlatformSharing, PlatformPanel {
    public var onOpen: (() -> Void)?
    public var onSave: (() -> Void)?
    public var chosen: [URL]?
    public init() {}
    public func cancel() {}
    public let isAvailable = false

    public func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        onOpen?()
        completion(chosen.map { .chosen($0) } ?? .failed)
        return self
    }

    public func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
                     completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        onSave?()
        completion(.failed)
        return self
    }

    public func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge,
                           completion: ((Bool) -> Void)?) {
        completion?(false)
    }
}

public final class HeadlessWindows {
    private final class Record {
        weak var window: AnyObject?
        var name: String?
        var state = PlatformWindowState()
        init(_ window: AnyObject) { self.window = window }
    }

    private struct Observer {
        weak var window: AnyObject?
        let events: [PlatformWindowEvent]
        let handler: (PlatformWindowEvent) -> Void
    }

    private struct Surface {
        weak var window: AnyObject?
        let isForeign: Bool
        let frame: CGRect
    }

    public var applicationIsActive = false
    public var applicationIsHidden = false
    public var applicationIsRightToLeft = false
    private var records: [Record] = []
    private var surfaces: [Surface] = []
    private let observers = PlatformObserverRegistry<Observer>()

    public init() {}

    public var observationCount: Int { observers.lock.withLock { observers.entries.count } }

    public func observationCount(of window: AnyObject) -> Int {
        observers.lock.withLock { observers.entries.values.filter { $0.window === window }.count }
    }

    public var keyWindow: AnyObject? { records.first { $0.window != nil && $0.state.isKey }?.window }

    public func state(of window: AnyObject) -> PlatformWindowState {
        records.first { $0.window === window }?.state ?? PlatformWindowState()
    }

    public func update(_ window: AnyObject, _ change: (inout PlatformWindowState) -> Void) {
        records.removeAll { $0.window == nil }
        let record = records.first { $0.window === window } ?? Record(window)
        if !records.contains(where: { $0 === record }) { records.append(record) }
        let old = record.state
        change(&record.state)
        let new = record.state
        if old.isKey != new.isKey { send(.focus, to: window) }
        if old.isMinimized != new.isMinimized { send(.minimization, to: window) }
        if old.isVisible != new.isVisible { send(.occlusion, to: window) }
    }

    public func close(_ window: AnyObject) {
        send(.close, to: window)
        update(window) { $0 = PlatformWindowState() }
        records.first { $0.window === window }?.name = nil
    }

    public func setName(_ name: String, of window: AnyObject) {
        update(window) { _ in }
        records.first { $0.window === window }?.name = name
    }

    fileprivate func hasWindow(named name: String) -> Bool {
        records.contains { $0.window != nil && $0.name == name }
    }

    public func bringToFront(_ window: AnyObject, frame: CGRect) {
        surfaces.removeAll { $0.window === window || $0.window == nil && !$0.isForeign }
        surfaces.insert(Surface(window: window, isForeign: false, frame: frame), at: 0)
    }

    public func bringForeignToFront(frame: CGRect) {
        surfaces.insert(Surface(window: nil, isForeign: true, frame: frame), at: 0)
    }

    fileprivate func hit(at point: CGPoint) -> PlatformWindowHit? {
        surfaces.removeAll { $0.window == nil && !$0.isForeign }
        for surface in surfaces {
            let frame = surface.frame.normalized
            guard frame.covers(point) else { continue }
            guard let window = surface.window else { return nil }
            let state = state(of: window)
            guard state.isOrderedIn, !state.isMinimized else { continue }
            return PlatformWindowHit(window: window, point: CGPoint(x: point.x - frame.origin.x, y: point.y - frame.origin.y))
        }
        return nil
    }

    public func send(_ event: PlatformWindowEvent, to window: AnyObject) {
        let ids = observers.lock.withLock { observers.matching { $0.window === window && $0.events.contains(event) } }
        observers.deliver(ids) { $0.handler(event) }
    }

    fileprivate func observe(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        observers.register(Observer(window: window, events: events, handler: handler))
    }
}

final class HeadlessApplication: PlatformApplication, PlatformInput {
    private let windows: HeadlessWindows
    private let appearance: PlatformAppearanceSource?

    init(windows: HeadlessWindows = HeadlessWindows(), appearance: PlatformAppearanceSource? = nil) { (self.windows, self.appearance) = (windows, appearance) }

    func windowState(_ window: AnyObject) -> PlatformWindowState { windows.state(of: window) }
    func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit? { windows.hit(at: screenPoint) }
    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        windows.observe(window, events, handler)
    }

    var isRunning: Bool { false }
    var isRightToLeft: Bool { windows.applicationIsRightToLeft }
    weak var delegate: AnyObject?
    func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
    func runModal(for window: AnyObject) -> Int { -1 }
    func stopModal(code: Int?) {}
    func abortModal() {}
    func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
    var isVisible: Bool { false }
    var icon: PlatformApplicationIcon?
    func makeStatusItem() -> PlatformStatusItem? { nil }
    func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
    func run() {}
    func notification(_ event: PlatformApplicationEvent) -> Notification.Name { Notification.Name("Platform.\(event)") }
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { appearance?.observeAppearance(handler) ?? PlatformBlockObservation({}) }
    var isActive: Bool { windows.applicationIsActive }
    var isHidden: Bool { windows.applicationIsHidden }
    var keyWindow: AnyObject? { windows.keyWindow }
    func activate(ignoringOtherApps: Bool) {}
    func activateCooperatively() {}
    func hide() {}
    func terminate() {}
    var restartArguments: [String] = []
    func relaunchAfterExit() throws { throw CocoaError(.featureUnsupported) }
    var deviceModelName: String { SystemDeviceModel.current?.name ?? "" }
    var dockBadgeLabel: String?
    func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { return 0 }
    var effectiveAppearance: PlatformAppearance { appearance?.effectiveAppearance ?? .light }
    private var assignedAccentColor: PlatformDeviceRGBA?
    var accentColor: PlatformDeviceRGBA? {
        get { assignedAccentColor ?? (appearance as? PlatformAccentSource)?.platformAccentColor }
        set { assignedAccentColor = newValue }
    }
    func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor {
        PlatformSystemColorValues.color(color, appearance: appearance ?? effectiveAppearance, accent: accentColor ?? Platform.current.application.accentColor)
    }
    func hasWindow(named name: String) -> Bool { windows.hasWindow(named: name) }

    let keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, idleTime: TimeInterval = 0
    let keyboardSelectionDidChange = Notification.Name("Platform.keyboardSelectionDidChange")
    var currentEvent: PlatformInputEvent? { nil }
    func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { nil }
    func postEvent(_ event: PlatformInputEvent, atStart: Bool) {}
    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { nil }
    func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { nil }
    var mouseLocation: CGPoint { CGPoint() }
    var pressedMouseButtons: Int { return 0 }
}

open class HeadlessInputHost: DesktopInputHost {
    public var currentEvent: DesktopInputEvent?
    public let mouseLocation = CGPoint(), pressedMouseButtons = 0, keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, idleTime: TimeInterval = 0
    public let keyboardSelectionDidChange = Notification.Name("Platform.keyboardSelectionDidChange")
    public init() {}
    public func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}

private final class HeadlessGlass: PlatformGlassFactory {
    let available = false
    var enabled: Bool { get { false } set {} }
    var blurEnabled = false
    func makeSurface(_ style: PlatformGlassStyle) -> PlatformGlassSurface? { nil }
    func makeGroup(flipped: Bool, spacing: CGFloat) -> PlatformGlassGroup? { nil }
    func beginRecording() {}
    func endRecording() {}
}
