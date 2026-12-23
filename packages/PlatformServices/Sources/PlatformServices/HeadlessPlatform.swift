import Foundation

final class HeadlessPlatform: PlatformServicing {
    let workspace: PlatformWorkspace = HeadlessWorkspace()
    let accessibility: PlatformAccessibility = HeadlessWorkspace()
    let pasteboard: PlatformPasteboard = MemoryPasteboard()
    let screens: PlatformScreens = HeadlessScreens()
    let formulaFonts: PlatformFormulaFonts = OpenTypeFormulaFonts()
    let cursor: PlatformCursor = HeadlessFeedback()
    let haptics: PlatformHaptics = HeadlessFeedback()
    let sounds: PlatformSounds = HeadlessFeedback()
    let notifications: PlatformNotifications = HeadlessNotifications()
    let filePanels: PlatformFilePanels = HeadlessFilePanels()
    let sharing: PlatformSharing = HeadlessFilePanels()
    let mediaControls: PlatformMediaControls = MemoryMediaControls()
    let capturePermissions: PlatformCapturePermissions = HeadlessCapturePermissions()
    let location: PlatformLocation = HeadlessLocation()
    let userVerification: PlatformUserVerification = HeadlessUserVerification()
    let application: PlatformApplication
    let input: PlatformInput
    let glass: PlatformGlassFactory = HeadlessGlass()
    let compositor: PlatformCompositor = HeadlessCompositor()
    let speech: PlatformSpeech
    private let lock = NSLock()
    private var named: [String: MemoryPasteboard] = [:]
    private let isolatedHelpers: IsolatedBackend
    private var isolatedServices: [String: IsolatedService] = [:]

    init(windows: HeadlessWindows = HeadlessWindows(), isolatedHelpers: IsolatedBackend = HeadlessIsolatedHelpers(), speech: PlatformSpeech = HeadlessSpeech()) {
        self.isolatedHelpers = isolatedHelpers
        self.speech = speech
        let application = HeadlessApplication(windows: windows)
        self.application = application
        self.input = application
    }

    func pasteboard(named name: String) -> PlatformPasteboard {
        lock.withLock {
            if let board = named[name] { return board }
            let board = MemoryPasteboard()
            named[name] = board
            return board
        }
    }

    func isolatedService(_ helper: IsolatedHelper) -> IsolatedService {
        lock.withLock {
            if let service = isolatedServices[helper.name] { return service }
            let service = IsolatedTransport(helper: helper, backend: isolatedHelpers)
            isolatedServices[helper.name] = service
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
    func announce(_ text: String) {}
    var voiceOverEnabled: Bool { return false }
    var switchControlEnabled: Bool { return false }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }
    func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation { return PlatformBlockObservation({}) }
}

public final class MemoryPasteboard: PlatformPasteboard {
    private let lock = NSLock()
    private var items: [PlatformPasteboardType: Data] = [:]
    private var declared: [PlatformPasteboardType] = []
    private var urls: [URL] = []
    private var count = 0

    public init() {}

    public var changeCount: Int { lock.withLock { count } }
    public var types: [PlatformPasteboardType] { lock.withLock { declared } }
    public var hasString: Bool { data(forType: .string) != nil }
    public var canReadImage: Bool {
        availableType(from: [.png, .tiff, .pdf, PlatformPasteboardType("public.jpeg")]) != nil
    }
    public var filePaths: [String]? {
        lock.withLock { urls.isEmpty ? nil : urls.map(\.path) }
    }
    public var pasteboardItems: [PlatformPasteboardItem] {
        lock.withLock {
            if !urls.isEmpty { return urls.map { PlatformPasteboardItem(types: declared, fileURL: $0) } }
            return declared.isEmpty ? [] : [PlatformPasteboardItem(types: declared, fileURL: nil)]
        }
    }

    public func clearContents() -> Int { declareTypes([]) }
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

    public func setString(_ string: String, forType type: PlatformPasteboardType) -> Bool {
        setData(Data(string.utf8), forType: type)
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
        lock.withLock { types.first { items[$0] != nil } }
    }

    public func writeFileURLs(_ urls: [URL]) -> Bool {
        _ = replace(urls.isEmpty ? [] : [.fileURL], urls: urls)
        return !urls.isEmpty
    }

    public func write(fileURLs: [URL], images: [PlatformImage]) -> Bool { writeFileURLs(fileURLs) }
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

private final class HeadlessPanel: PlatformPanel {
    func cancel() {}
}

private final class HeadlessFilePanels: PlatformFilePanels, PlatformSharing {
    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        completion(.failed)
        return HeadlessPanel()
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?,
              completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        completion(.failed)
        return HeadlessPanel()
    }

    func showPicker(items: [PlatformShareItem], relativeTo rectInWindow: CGRect, in window: AnyObject, preferredEdge: PlatformRectEdge,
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
    private var observers: [Int: Observer] = [:]
    private var nextObserver = 0

    public init() {}

    public var observationCount: Int { observers.count }

    public func observationCount(of window: AnyObject) -> Int {
        observers.values.filter { $0.window === window }.count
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
        for surface in surfaces where surface.frame.contains(point) {
            guard let window = surface.window else { return nil }
            guard state(of: window).isOrderedIn else { continue }
            return PlatformWindowHit(window: window, point: CGPoint(x: point.x - surface.frame.minX, y: point.y - surface.frame.minY))
        }
        return nil
    }

    public func send(_ event: PlatformWindowEvent, to window: AnyObject) {
        for id in observers.keys.sorted() {
            guard let observer = observers[id], observer.window === window, observer.events.contains(event) else { continue }
            observer.handler(event)
        }
    }

    fileprivate func observe(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        nextObserver += 1
        let id = nextObserver
        observers[id] = Observer(window: window, events: events, handler: handler)
        return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
    }
}

public final class HeadlessInputEvent: PlatformInputEvent {
    public let kind: PlatformEventKind
    public let timestamp: TimeInterval
    public let hostWindow: PlatformWindow?
    public let clickCount: Int
    public let stage: Int
    public let isARepeat: Bool
    public let characters: String?
    public let charactersIgnoringModifiers: String?
    public let scrollingDeltaX: CGFloat
    public let scrollingDeltaY: CGFloat
    public let hasPreciseScrollingDeltas: Bool
    public let keyPress: UInt16?
    public let modifiers: PlatformModifierFlags
    public let locationInWindow: CGPoint
    public let scrollPhase: PlatformScrollPhase
    public let momentumScrollPhase: PlatformScrollPhase
    public let deltaX: CGFloat
    public let deltaY: CGFloat

    public init(
        kind: PlatformEventKind,
        timestamp: TimeInterval = PlatformClock.now,
        hostWindow: PlatformWindow? = nil,
        clickCount: Int = 1,
        stage: Int = 0,
        isARepeat: Bool = false,
        characters: String? = nil,
        charactersIgnoringModifiers: String? = nil,
        scrollingDeltaX: CGFloat = 0,
        scrollingDeltaY: CGFloat = 0,
        hasPreciseScrollingDeltas: Bool = false,
        keyPress: UInt16? = nil,
        modifiers: PlatformModifierFlags = [],
        locationInWindow: CGPoint? = nil,
        scrollPhase: PlatformScrollPhase = .none,
        momentumScrollPhase: PlatformScrollPhase = .none,
        deltaX: CGFloat = 0,
        deltaY: CGFloat = 0
    ) {
        self.kind = kind
        self.timestamp = timestamp
        self.hostWindow = hostWindow
        self.clickCount = clickCount
        self.stage = stage
        self.isARepeat = isARepeat
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.scrollingDeltaX = scrollingDeltaX
        self.scrollingDeltaY = scrollingDeltaY
        self.hasPreciseScrollingDeltas = hasPreciseScrollingDeltas
        self.keyPress = keyPress
        self.modifiers = modifiers
        self.locationInWindow = locationInWindow ?? .zero
        self.scrollPhase = scrollPhase
        self.momentumScrollPhase = momentumScrollPhase
        self.deltaX = deltaX
        self.deltaY = deltaY
    }

    public func copy(removing removed: PlatformModifierFlags) -> HeadlessInputEvent {
        HeadlessInputEvent(
            kind: kind,
            timestamp: timestamp,
            hostWindow: hostWindow,
            clickCount: clickCount,
            stage: stage,
            isARepeat: isARepeat,
            characters: characters,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            scrollingDeltaX: scrollingDeltaX,
            scrollingDeltaY: scrollingDeltaY,
            hasPreciseScrollingDeltas: hasPreciseScrollingDeltas,
            keyPress: keyPress,
            modifiers: modifiers.subtracting(removed),
            locationInWindow: locationInWindow,
            scrollPhase: scrollPhase,
            momentumScrollPhase: momentumScrollPhase,
            deltaX: deltaX,
            deltaY: deltaY
        )
    }

    public func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? {
        copy(removing: removed)
    }
}

public final class HeadlessApplication: PlatformApplication, PlatformInput {
    private let windows: HeadlessWindows
    public var recordedPointerRequests: [PlatformPointerEventRequest] = []
    public var recordedPostedEvents: [(event: PlatformInputEvent, atStart: Bool)] = []
    public var stubbedCurrentEvent: PlatformInputEvent?
    public var failsPointerEventCreation = false

    public init(windows: HeadlessWindows = HeadlessWindows()) { self.windows = windows }

    public func resetInputRecorder() {
        recordedPointerRequests.removeAll()
        recordedPostedEvents.removeAll()
        stubbedCurrentEvent = nil
        failsPointerEventCreation = false
    }

    public func windowState(_ window: AnyObject) -> PlatformWindowState { windows.state(of: window) }
    public func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit? { windows.hit(at: screenPoint) }
    public func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation {
        windows.observe(window, events, handler)
    }

    public var isRunning: Bool { false }
    public var isRightToLeft: Bool { windows.applicationIsRightToLeft }
    public weak var delegate: AnyObject?
    public func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
    public func runModal(for window: AnyObject) -> Int { -1 }
    public func stopModal(code: Int?) {}
    public func abortModal() {}
    public func sendAction(named name: String, from sender: AnyObject?) -> Bool { false }
    public var isVisible: Bool { false }
    public var icon: PlatformApplicationIcon?
    public func makeStatusItem() -> PlatformStatusItem? { nil }
    public func setActivationPolicy(_ policy: PlatformActivationPolicy) {}
    public func run() {}
    public func notification(_ event: PlatformApplicationEvent) -> Notification.Name { Notification.Name("Platform.\(event)") }
    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    public var isActive: Bool { windows.applicationIsActive }
    public var isHidden: Bool { windows.applicationIsHidden }
    public var keyWindow: AnyObject? { windows.keyWindow }
    public func activate(ignoringOtherApps: Bool) {}
    public func activateCooperatively() {}
    public func hide() {}
    public func terminate() {}
    public func relaunchAfterExit() throws { throw CocoaError(.featureUnsupported) }
    public let deviceModelName = ""
    public var dockBadgeLabel: String?
    public func requestUserAttention(_ request: PlatformAttentionRequest) -> Int { return 0 }
    public var effectiveAppearance: PlatformAppearance { return .light }
    public var accentColor: PlatformDeviceRGBA?
    public func keepDisplayAwake(reason: String) -> PlatformObservation? { nil }
    public func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor { PlatformColor(red: 0, green: 122.0 / 255, blue: 1) }
    public func hasWindow(named name: String) -> Bool { windows.hasWindow(named: name) }

    public let keyboardLanguages: [String] = []
    public let keyboardLanguage: String? = nil
    public let idleTime: TimeInterval = 0
    public let keyboardSelectionDidChange = Notification.Name("Platform.keyboardSelectionDidChange")
    public var currentEvent: PlatformInputEvent? { stubbedCurrentEvent }
    public func pointerEvent(_ request: PlatformPointerEventRequest) -> PlatformInputEvent? {
        recordedPointerRequests.append(request)
        if failsPointerEventCreation { return nil }
        return HeadlessInputEvent(
            kind: request.kind,
            timestamp: request.timestamp,
            hostWindow: request.window,
            clickCount: request.clickCount,
            modifiers: request.modifiers,
            locationInWindow: request.location
        )
    }
    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) {
        recordedPostedEvents.append((event, atStart))
    }
    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { nil }
    public func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { nil }
    public var mouseLocation: CGPoint { return .zero }
    public var pressedMouseButtons: Int { return 0 }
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
