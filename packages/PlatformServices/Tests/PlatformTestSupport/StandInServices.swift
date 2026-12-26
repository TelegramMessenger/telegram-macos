import Foundation
import PlatformServices

open class StandInApplicationHost {
    open var windows: [AnyObject] = []
    public var icon: PlatformApplicationIcon?, status: PlatformStatusItem?, accentColor: PlatformDeviceRGBA?
    public var isRightToLeft = false, effectiveAppearance: PlatformAppearance
    public var events: [() -> Void] = [], quits = 0, policy = PlatformActivationPolicy.regular
    public private(set) var appearanceChanged: (() -> Void)?
    public let deviceModelName: String

    public init(name: String = "", appearance: PlatformAppearance = .light) { (deviceModelName, effectiveAppearance) = (name, appearance) }

    public func quit() { quits += 1 }
    public func dispatchModalEvent(for window: AnyObject) -> Bool {
        guard !events.isEmpty else { return false }
        events.removeFirst()()
        return true
    }
    public func sendAction(named name: String, from sender: AnyObject?) -> Bool { sender === windows.first }
    open func hide() {}
    public func setActivationPolicy(_ policy: PlatformActivationPolicy) { self.policy = policy }
    public func makeStatusItem() -> PlatformStatusItem? { status }
    public func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation {
        appearanceChanged = handler
        return PlatformBlockObservation { [weak self] in self?.appearanceChanged = nil }
    }
    open func windowHit(at point: CGPoint) -> PlatformWindowHit? { windows.first.map { PlatformWindowHit(window: $0, point: point) } }
    public func competingWindow(excluding window: AnyObject?) -> PlatformWindow? { nil }
    open func relaunchAfterExit() throws {}
    public func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance) -> PlatformColor {
        PlatformColor(red: appearance == .dark ? 0 : 1, green: 0, blue: 0)
    }
}

open class StandInWorkspace {
    public init() {}
    open var frontmostApplication: PlatformRunningApplication? { nil }
    open func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
    public func open(_ url: URL) -> Bool { false }
    public func open(_ urls: [URL], withApplicationAt application: URL) {}
    public func openFile(_ path: String) -> Bool { false }
    public func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
    public func activateFileViewerSelecting(_ urls: [URL]) {}
    public func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    public func urlForApplication(toOpen url: URL) -> URL? { nil }
    open func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
    open func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
    open func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {}
    open func markDownloaded(_ file: URL) {}
    public func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
    open func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

public final class SleepWorkspace: DesktopWorkspace {
    private let listeners = Listeners<(event: PlatformWorkspaceEvent, handler: () -> Void)>()

    public init() { super.init(base: Platform.headless().workspace) }

    public func count(_ event: PlatformWorkspaceEvent) -> Int { listeners.all.filter { $0.event == event }.count }
    public func fire(_ event: PlatformWorkspaceEvent) { listeners.all.filter { $0.event == event }.forEach { $0.handler() } }
    override public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { listeners.add((event, handler)) }
}

open class StandInSounds: PlatformSounds, PlatformSound {
    public var volume: Float = 1, log: [String] = []

    public init() {}
    open func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
    open func beep() {}
    open func playSystemSound(contentsOf url: URL) -> Bool { false }
    open func sound(named name: String) -> PlatformSound? { nil }
    open func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { nil }
    public func sound(data: Data) -> PlatformSound? { nil }
    open func play() -> Bool { true }
    public func stop() -> Bool { true }
}

open class StandInServices {
    public let base: PlatformServicing

    public init(_ base: PlatformServicing = Platform.headless()) { self.base = base }

    public var workspace: PlatformWorkspace { base.workspace }
    public var accessibility: PlatformAccessibility { base.accessibility }
    public var pasteboard: PlatformPasteboard { base.pasteboard }
    public var screens: PlatformScreens { base.screens }
    public var cursor: PlatformCursor { base.cursor }
    public var haptics: PlatformHaptics { base.haptics }
    public var sounds: PlatformSounds { base.sounds }
    public var notifications: PlatformNotifications { base.notifications }
    public var filePanels: PlatformFilePanels { base.filePanels }
    public var sharing: PlatformSharing { base.sharing }
    public var mediaControls: PlatformMediaControls { base.mediaControls }
    public var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
    public var location: PlatformLocation { base.location }
    public var userVerification: PlatformUserVerification { base.userVerification }
    open var application: PlatformApplication { base.application }
    public var input: PlatformInput { base.input }
    public var glass: PlatformGlassFactory { base.glass }
    public var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    public var compositor: PlatformCompositor { base.compositor }
    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
}

open class StandInInput: DesktopInputHost {
    public var currentEvent: DesktopInputEvent?, mouseLocation = CGPoint.zero, pressedMouseButtons = 0, idleTime: TimeInterval = 0
    public var keyboardLanguages: [String] = [], keyboardLanguage: String?, posted: [(event: DesktopInputEvent, atStart: Bool)] = []
    public let keyboardSelectionDidChange = Notification.Name("StandInInput.keyboardSelectionDidChange")

    public init() {}
    open func postEvent(_ event: DesktopInputEvent, atStart: Bool) { posted.append((event, atStart)) }
}
