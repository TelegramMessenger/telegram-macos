import Foundation
import CoreGraphics

public enum PlatformAttentionRequest: Hashable { case informational, critical }
public enum PlatformAppearance: Hashable { case light, dark }
public enum PlatformActivationPolicy { case regular, accessory, prohibited }
public typealias PlatformDeviceRGBA = (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat)

public protocol PlatformApplicationIcon: AnyObject {
    var size: CGSize { get }
    func bitmap(pixelSize: CGSize) -> CGImage?
}

public protocol PlatformStatusItem: AnyObject {
    func remove()
    func setIcon(_ icon: PlatformStatusIcon?)
    func setTooltip(_ tooltip: String?)
    func setMenu(_ menu: [PlatformStatusMenuItem])
}

public extension PlatformStatusItem {
    func setIcon(_ icon: PlatformStatusIcon?) {}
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

    public init(id: String, title: String, isEnabled: Bool = true, isChecked: Bool = false, children: [PlatformStatusMenuItem] = []) {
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
    }

    public static func separator(id: String) -> PlatformStatusMenuItem {
        PlatformStatusMenuItem(separatorWithID: id)
    }
}

public protocol PlatformApplication: AnyObject {
    var isRunning: Bool { get }
    var isRightToLeft: Bool { get }
    var delegate: AnyObject? { get set }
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
    func observeAppearance(_ handler: @escaping () -> Void) -> PlatformObservation
    func windowState(_ window: AnyObject) -> PlatformWindowState
    func windowHit(at screenPoint: CGPoint) -> PlatformWindowHit?
    func observeWindow(_ window: AnyObject, _ events: [PlatformWindowEvent], _ handler: @escaping (PlatformWindowEvent) -> Void) -> PlatformObservation
    var isActive: Bool { get }
    var isHidden: Bool { get }
    var keyWindow: AnyObject? { get }
    func activate(ignoringOtherApps: Bool)
    func activateCooperatively()
    func hide()
    func terminate()
    var dockBadgeLabel: String? { get set }
    @discardableResult func requestUserAttention(_ request: PlatformAttentionRequest) -> Int
    var effectiveAppearance: PlatformAppearance { get }
    var accentColor: PlatformDeviceRGBA? { get }
    func hasWindow(named name: String) -> Bool
    var signingCertificateDigest: String? { get }
}

public extension PlatformApplication {
    var signingCertificateDigest: String? { nil }
}

public enum PlatformApplicationEvent: CaseIterable {
    case didBecomeActive, didResignActive, didHide, didUnhide
    case willTerminate, willResignActive, didChangeScreenParameters, didChangeOcclusionState, didFinishLaunching
}

public struct PlatformModifierFlags: OptionSet, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let shift = PlatformModifierFlags(rawValue: 1 << 17)
    public static let control = PlatformModifierFlags(rawValue: 1 << 18)
    public static let option = PlatformModifierFlags(rawValue: 1 << 19)
    public static let command = PlatformModifierFlags(rawValue: 1 << 20)
    public static let function = PlatformModifierFlags(rawValue: 1 << 23)
}

public protocol PlatformInputEvent: AnyObject {
    var modifiers: PlatformModifierFlags { get }
    var locationInWindow: CGPoint { get }
}

public protocol PlatformInput: AnyObject {
    var currentEvent: PlatformInputEvent? { get }
    func postEvent(_ event: PlatformInputEvent, atStart: Bool)
    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation?
    func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation?
    var mouseLocation: CGPoint { get }
    var pressedMouseButtons: Int { get }
    func latinCharacter(forKeyCode keyCode: UInt16) -> String?
    var hasMonitoringPermission: Bool { get }
    func requestMonitoringPermission()
}

public extension PlatformInput {
    func latinCharacter(forKeyCode keyCode: UInt16) -> String? { nil }
    var hasMonitoringPermission: Bool { false }
    func requestMonitoringPermission() {}
}
