import Foundation
import PlatformServices

final class RecordingNotifications: PlatformNotifications {
    private(set) var posted: [PlatformNotificationRequest] = []
    private(set) var shown: [PlatformDeliveredNotification] = []
    private(set) var queued: [PlatformDeliveredNotification] = []
    private(set) var categories: [PlatformNotificationCategory] = []
    private(set) var questions = 0
    var holds = false
    var status = PlatformNotificationAuthorization.authorized
    let isSupported = true
    weak var delegate: PlatformNotificationsDelegate?

    func setCategories(_ categories: [PlatformNotificationCategory]) { self.categories = categories }
    func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        questions += 1
        completion(status != .denied)
    }
    func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) { completion(status) }
    func soundsEnabled(_ completion: @escaping (Bool) -> Void) { completion(true) }
    func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion(shown) }
    func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) { completion(queued) }
    func removeDelivered(identifiers: [String]) { shown.removeAll { identifiers.contains($0.identifier) } }
    func removePending(identifiers: [String]) { queued.removeAll { identifiers.contains($0.identifier) } }

    func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        posted.append(request)
        let notification = PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo)
        if holds { queued.append(notification) } else { show(notification) }
        completion?(nil)
    }

    private func show(_ notification: PlatformDeliveredNotification) {
        shown.append(notification)
        delegate?.platformNotificationDelivered(notification)
    }

    func answer(_ request: PlatformNotificationRequest, _ response: PlatformNotificationResponse) {
        delegate?.platformNotification(PlatformDeliveredNotification(identifier: request.identifier, userInfo: request.userInfo), didReceive: response)
    }
}

final class RecordingApplication: PlatformApplication {
    private let base: PlatformApplication
    private let windows: HeadlessWindows
    private(set) var activations = 0
    private(set) var attention: [PlatformAttentionRequest] = []
    var isRunning = true

    init(_ base: PlatformApplication, _ windows: HeadlessWindows) { (self.base, self.windows) = (base, windows) }

    func setActive(_ active: Bool) {
        windows.applicationIsActive = active
        NotificationCenter.default.post(name: notification(active ? .didBecomeActive : .didResignActive), object: nil)
    }

    func activate(ignoringOtherApps: Bool) {
        activations += 1
        setActive(true)
    }

    func requestUserAttention(_ request: PlatformAttentionRequest) -> Int {
        attention.append(request)
        return attention.count
    }

    var isActive: Bool { base.isActive }
    var dockBadgeLabel: String? {
        get { base.dockBadgeLabel }
        set { base.dockBadgeLabel = newValue }
    }
    var delegate: AnyObject? {
        get { base.delegate }
        set { base.delegate = newValue }
    }
    var icon: PlatformApplicationIcon? {
        get { base.icon }
        set { base.icon = newValue }
    }
    var isRightToLeft: Bool { base.isRightToLeft }
    var isVisible: Bool { base.isVisible }
    var isHidden: Bool { base.isHidden }
    var keyWindow: AnyObject? { base.keyWindow }
    var deviceModelName: String { base.deviceModelName }
    var effectiveAppearance: PlatformAppearance { base.effectiveAppearance }
    var accentColor: PlatformDeviceRGBA? { base.accentColor }
    var readableImageTypes: [String] { base.readableImageTypes }
    func restrictImageFormats(to types: [String]) -> Bool { base.restrictImageFormats(to: types) }
    func typeIdentifier(forFileExtension fileExtension: String) -> String? { base.typeIdentifier(forFileExtension: fileExtension) }
    func typeIdentifier(_ type: String, conformsTo parent: String) -> Bool { base.typeIdentifier(type, conformsTo: parent) }
    func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { base.competingWindow(excluding: window) }
    func runModal(for window: AnyObject) -> Int { base.runModal(for: window) }
    func stopModal(code: Int?) { base.stopModal(code: code) }
    func abortModal() { base.abortModal() }
    func sendAction(named name: String, from sender: AnyObject?) -> Bool { base.sendAction(named: name, from: sender) }
    func makeStatusItem() -> PlatformStatusItem? { base.makeStatusItem() }
    func setActivationPolicy(_ policy: PlatformActivationPolicy) { base.setActivationPolicy(policy) }
    func run() { base.run() }
    func notification(_ event: PlatformApplicationEvent) -> Notification.Name { base.notification(event) }
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation { base.observeAppearance(handler) }
    func windowState(_ window: AnyObject) -> PlatformWindowState { base.windowState(window) }
    func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit? { base.windowHit(at: screenPoint) }
    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation { base.observeWindow(window, events, handler) }
    func activateCooperatively() { base.activateCooperatively() }
    func hide() { base.hide() }
    func terminate() { base.terminate() }
    func relaunchAfterExit() throws { try base.relaunchAfterExit() }
    func keepDisplayAwake(reason: String) -> PlatformObservation? { base.keepDisplayAwake(reason: reason) }
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor { base.systemColor(color, appearance: appearance) }
    func hasWindow(named name: String) -> Bool { base.hasWindow(named: name) }
}

final class RecordingPanels: PlatformFilePanels {
    private let base: PlatformFilePanels
    private(set) var names: [String?] = []
    var target: URL?

    init(_ base: PlatformFilePanels) { self.base = base }

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        base.open(request, host: host, willPresent: willPresent, completion: completion)
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel {
        names.append(request.nameFieldStringValue)
        return base.save(request, host: host, willPresent: willPresent) { [target] _ in completion(target.map { .chosen($0) } ?? .cancelled) }
    }
}

final class RecordingPlatform: PlatformServicing {
    private let base: PlatformServicing
    let panels: RecordingPanels
    let recorded = RecordingNotifications()
    let app: RecordingApplication

    init(_ base: PlatformServicing? = nil) {
        let windows = HeadlessWindows()
        self.base = base ?? Platform.headless(windows: windows)
        app = RecordingApplication(self.base.application, windows)
        panels = RecordingPanels(self.base.filePanels)
    }

    var notifications: PlatformNotifications { recorded }
    var application: PlatformApplication { app }
    var workspace: PlatformWorkspace { base.workspace }
    var accessibility: PlatformAccessibility { base.accessibility }
    var pasteboard: PlatformPasteboard { base.pasteboard }
    var screens: PlatformScreens { base.screens }
    var cursor: PlatformCursor { base.cursor }
    var haptics: PlatformHaptics { base.haptics }
    var sounds: PlatformSounds { base.sounds }
    var speech: PlatformSpeech { base.speech }
    var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
    var filePanels: PlatformFilePanels { panels }
    var sharing: PlatformSharing { base.sharing }
    var mediaControls: PlatformMediaControls { base.mediaControls }
    var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
    var location: PlatformLocation { base.location }
    var userVerification: PlatformUserVerification { base.userVerification }
    var input: PlatformInput { base.input }
    var glass: PlatformGlassFactory { base.glass }
    var fonts: PlatformFonts { base.fonts }
    var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    var compositor: PlatformCompositor { base.compositor }
    func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
    func isolatedService(_ helper: IsolatedHelper) -> IsolatedService { base.isolatedService(helper) }
}
