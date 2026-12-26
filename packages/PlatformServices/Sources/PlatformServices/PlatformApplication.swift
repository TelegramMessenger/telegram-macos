import Foundation

public enum PlatformAttentionRequest: Hashable { case informational, critical }
public enum PlatformAppearance: Hashable { case light, dark }
public enum PlatformSystemColor: CaseIterable { case red, orange, yellow, green, teal, blue, gray, label, secondaryLabel, placeholder, link, textBackground, selection, inactiveSelection }
public enum PlatformActivationPolicy { case regular, accessory, prohibited }
public typealias PlatformDeviceRGBA = (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)

public protocol PlatformApplicationIcon: AnyObject {
    var size: CGSize { get }
    func bitmap(pixelSize: CGSize) -> PlatformImage?
}

public protocol PlatformStatusItem: AnyObject {
    var onActivate: (() -> Void)? { get set }
    var onMenuAction: ((String) -> Void)? { get set }
    var onMenuOpen: (() -> [PlatformStatusMenuItem])? { get set }
    func remove()
    func setIcon(_ icon: PlatformStatusIcon?)
    func setImage(_ nativeImage: AnyObject?, isTemplate: Bool)
    func setTooltip(_ tooltip: String?)
    func setMenu(_ menu: [PlatformStatusMenuItem])
}

public extension PlatformStatusItem {
    var onActivate: (() -> Void)? {
        get { nil }
        set {}
    }
    var onMenuAction: ((String) -> Void)? {
        get { nil }
        set {}
    }
    var onMenuOpen: (() -> [PlatformStatusMenuItem])? {
        get { nil }
        set {}
    }
    func setIcon(_ icon: PlatformStatusIcon?) {}
    func setImage(_ nativeImage: AnyObject?, isTemplate: Bool) {}
    func setTooltip(_ tooltip: String?) {}
    func setMenu(_ menu: [PlatformStatusMenuItem]) {}
}

public struct PlatformStatusIcon: Equatable {
    public let name: String
    public let isTemplate: Bool

    public init(name: String, isTemplate: Bool = true) {
        self.name = name
        self.isTemplate = isTemplate
    }
}

public struct PlatformStatusMenuItem: Equatable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let isChecked: Bool
    public let isSeparator: Bool
    public let children: [PlatformStatusMenuItem]
    public let image: PlatformStatusMenuImage?

    public init(id: String, title: String, isEnabled: Bool = true, isChecked: Bool = false, children: [PlatformStatusMenuItem] = [], nativeImage: AnyObject? = nil) {
        self.image = nativeImage.map(PlatformStatusMenuImage.init)
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.isSeparator = false
        self.children = children
    }

    public static let separator = PlatformStatusMenuItem(separatorWithID: "")

    private init(separatorWithID id: String) {
        self.id = id
        self.title = ""
        self.isEnabled = false
        self.isChecked = false
        self.isSeparator = true
        self.children = []
        self.image = nil
    }

    public static func separator(id: String) -> PlatformStatusMenuItem {
        PlatformStatusMenuItem(separatorWithID: id)
    }
}

public struct PlatformStatusMenuImage: Equatable {
    public let native: AnyObject
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.native === rhs.native }
}

public protocol PlatformAppearanceSource: AnyObject {
    var effectiveAppearance: PlatformAppearance { get }
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation
}

public protocol PlatformApplication: PlatformAppearanceSource {
    func restrictImageFormats(to types: [String]) -> Bool
    var readableImageTypes: [String] { get }
    func typeIdentifier(forFileExtension fileExtension: String) -> String?
    func preferredFilenameExtension(forTypeIdentifier type: String) -> String?
    func typeIdentifier(_ type: String, conformsTo parent: String) -> Bool
    var isRunning: Bool { get }
    var isRightToLeft: Bool { get }
    var delegate: AnyObject? { get set }
    func competingWindow(excluding window: AnyObject?) -> PlatformWindow?
    @discardableResult func runModal(for window: AnyObject) -> Int
    func stopModal(code: Int?)
    func abortModal()
    @discardableResult func sendAction(named name: String, from sender: AnyObject?) -> Bool
    var isVisible: Bool { get }
    var icon: PlatformApplicationIcon? { get set }
    func makeStatusItem() -> PlatformStatusItem?
    func setActivationPolicy(_ policy: PlatformActivationPolicy)
    func run()
    func notification(_ event: PlatformApplicationEvent) -> Notification.Name
    func windowState(_ window: AnyObject) -> PlatformWindowState
    func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit?
    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation
    var isActive: Bool { get }
    var isHidden: Bool { get }
    var keyWindow: AnyObject? { get }
    var activeWindowColorSpace: PlatformColorSpace? { get }
    func activate(ignoringOtherApps: Bool)
    func activateCooperatively()
    func hide()
    func terminate()
    var restartArguments: [String] { get set }
    func relaunchAfterExit() throws
    var deviceModelName: String { get }
    var dockBadgeLabel: String? { get set }
    @discardableResult func requestUserAttention(_ request: PlatformAttentionRequest) -> Int
    var accentColor: PlatformDeviceRGBA? { get }
    func keepDisplayAwake(reason: String) -> PlatformObservation?
    func systemColor(_ color: PlatformSystemColor, appearance: PlatformAppearance?) -> PlatformColor
    func hasWindow(named name: String) -> Bool
    var canShowDefinition: Bool { get }
    func showDefinition(_ text: String, at pointInWindow: CGPoint, in window: AnyObject)
    func openWindow(showing content: AnyObject, title: String, size: CGSize, onClose: @escaping () -> Void) -> PlatformContentWindow?
    var signingCertificateDigest: String? { get }
    func makeAuxiliaryWindow(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) -> PlatformAuxiliaryWindow?
    func makeTypedField(label: String, rule: PlatformTypedTextRule, changed: @escaping (String) -> Void) -> PlatformTypedField?
}

public extension PlatformApplication {
    var activeWindowColorSpace: PlatformColorSpace? { nil }
    var signingCertificateDigest: String? { nil }
    var canShowDefinition: Bool { false }
    func showDefinition(_ text: String, at pointInWindow: CGPoint, in window: AnyObject) {}
    func openWindow(showing content: AnyObject, title: String, size: CGSize, onClose: @escaping () -> Void) -> PlatformContentWindow? { nil }
}

public enum PlatformApplicationEvent: CaseIterable {
    case didBecomeActive, didResignActive, didHide, didUnhide
    case willTerminate, willResignActive, didChangeScreenParameters, didChangeOcclusionState, didFinishLaunching, didChangeSystemColors
    case windowDidBecomeKey, windowDidResignKey, windowDidBecomeMain, windowDidResize, windowDidMove, windowWillClose, windowDidMiniaturize
    case windowDidDeminiaturize, windowDidChangeScreen, windowDidChangeBacking, windowDidChangeOcclusion, windowWillEnterFullScreen, windowDidExitFullScreen
}

public struct PlatformModifierFlags: OptionSet, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let capsLock = PlatformModifierFlags(rawValue: 1 << 16)
    public static let shift = PlatformModifierFlags(rawValue: 1 << 17)
    public static let control = PlatformModifierFlags(rawValue: 1 << 18)
    public static let option = PlatformModifierFlags(rawValue: 1 << 19)
    public static let command = PlatformModifierFlags(rawValue: 1 << 20)
    public static let numericPad = PlatformModifierFlags(rawValue: 1 << 21)
    public static let function = PlatformModifierFlags(rawValue: 1 << 23)
}

public enum PlatformScrollPhase: Equatable, Sendable {
    case none, mayBegin, began, active, ended, cancelled
}

public enum PlatformEventKind: Hashable {
    case mouseDown, mouseDragged, mouseUp, rightMouseDown, rightMouseDragged, rightMouseUp, otherMouseDown, otherMouseDragged, otherMouseUp
    case mouseMoved, mouseEntered, mouseExited, pressure, scroll, swipe, magnify, rotate, keyDown, keyUp, modifiersChanged, other

    public var mask: UInt64 {
        switch self {
        case .mouseDown: return 1 << 1
        case .mouseUp: return 1 << 2
        case .rightMouseDown: return 1 << 3
        case .rightMouseUp: return 1 << 4
        case .mouseMoved: return 1 << 5
        case .mouseDragged: return 1 << 6
        case .rightMouseDragged: return 1 << 7
        case .mouseEntered: return 1 << 8
        case .mouseExited: return 1 << 9
        case .keyDown: return 1 << 10
        case .keyUp: return 1 << 11
        case .modifiersChanged: return 1 << 12
        case .rotate: return 1 << 18
        case .scroll: return 1 << 22
        case .otherMouseDown: return 1 << 25
        case .otherMouseUp: return 1 << 26
        case .otherMouseDragged: return 1 << 27
        case .magnify: return 1 << 30
        case .swipe: return 1 << 31
        case .pressure: return 1 << 34
        case .other: return 0
        }
    }
}

public protocol PlatformWidgetSurface: PlatformHost {
    func acceptsWidgetInput(_ event: PlatformInputEvent) -> Bool
    func resignWidgetFocus()
    func onWidgetWindowChange(_ leave: (() -> Void)?)
    func routeWidgetPointer(_ event: PlatformInputEvent) -> Bool
    func capturesWidgetGesture(_ event: PlatformInputEvent) -> Bool
    func deliverWidgetGesture(_ event: PlatformInputEvent)
    func routeWidgetKey(_ event: PlatformInputEvent, down: Bool)
}

public protocol PlatformInputEvent: AnyObject {
    var kind: PlatformEventKind { get }
    var timestamp: TimeInterval { get }
    var hostWindow: PlatformWindow? { get }
    var clickCount: Int { get }
    var stage: Int { get }
    var isARepeat: Bool { get }
    var characters: String? { get }
    var charactersIgnoringModifiers: String? { get }
    var scrollingDeltaX: CGFloat { get }
    var scrollingDeltaY: CGFloat { get }
    var hasPreciseScrollingDeltas: Bool { get }
    var keyPress: UInt16? { get }
    var modifiers: PlatformModifierFlags { get }
    var locationInWindow: CGPoint { get }
    var displayLocation: CGPoint? { get }
    func moved(to point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent?
    func replayed(as kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent?
    var scrollPhase: PlatformScrollPhase { get }
    var momentumScrollPhase: PlatformScrollPhase { get }
    var deltaX: CGFloat { get }
    var deltaY: CGFloat { get }
    func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent?
    var isFromHardware: Bool { get }
}

public extension PlatformInputEvent {
    func removingModifiers(_ removed: PlatformModifierFlags) -> PlatformInputEvent? { modifiers.isDisjoint(with: removed) ? self : nil }
    var isFromHardware: Bool { false }

    func isReturn(withCommand: Bool) -> Bool {
        guard keyPress == 0x24 || keyPress == 0x4C else { return false }
        return withCommand ? modifiers.contains(.command) : [0, 1 << 16, 1 << 21].contains(modifiers.rawValue)
    }

    var displayLocation: CGPoint? { nil }
    func moved(to point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { nil }
    func replayed(as kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { nil }
}

public protocol PlatformInput: AnyObject {
    var keyboardLanguages: [String] { get }
    var typingLanguages: [String] { get }
    var keyboardLanguage: String? { get }
    var keyboardSelectionDidChange: Notification.Name { get }
    var idleTime: TimeInterval { get }
    var interactionIdleTime: TimeInterval { get }
    var hardwareClickOrKeyIdleTime: TimeInterval { get }
    var currentEvent: PlatformInputEvent? { get }
    func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent?
    func postEvent(_ event: PlatformInputEvent, atStart: Bool)
    func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation?
    func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation?
    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation?
    func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation?
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    func latinCharacter(forKeyCode keyCode: UInt16) -> String?
    var hasMonitoringPermission: Bool { get }
    func requestMonitoringPermission()
}

public extension PlatformInput {
    func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { nil }
    func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? { nil }
    func latinCharacter(forKeyCode keyCode: UInt16) -> String? { nil }
    var hasMonitoringPermission: Bool { false }
    func requestMonitoringPermission() {}
}

public extension PlatformInput {
    var typingLanguages: [String] { keyboardLanguages }
    var interactionIdleTime: TimeInterval { idleTime }
    var hardwareClickOrKeyIdleTime: TimeInterval { .infinity }
    var keyboardLocale: String {
        keyboardLanguage.map { language in SystemLanguage.formats.regionCode.map { language + "-" + $0 } ?? language } ?? "Unknown"
    }
}

public extension PlatformInput {
    func monitorLocal(_ kinds: Set<PlatformEventKind>, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
        monitorLocal(mask: kinds.reduce(0) { $0 | $1.mask }, handler: handler)
    }

    func monitorGlobal(_ kinds: Set<PlatformEventKind>, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? {
        monitorGlobal(mask: kinds.reduce(0) { $0 | $1.mask }, handler: handler)
    }

    func pressEvent(in window: PlatformWindow, at location: @autoclosure () -> CGPoint) -> PlatformInputEvent? {
        if let current = currentEvent, current.hostWindow === window, [.mouseDown, .mouseUp, .rightMouseDown, .rightMouseUp].contains(current.kind) { return current }
        return pointerEvent(.mouseDown, at: location(), in: window)
    }
}
