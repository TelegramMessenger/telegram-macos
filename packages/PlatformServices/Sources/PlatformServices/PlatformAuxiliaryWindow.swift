import Foundation

public enum PlatformAuxiliaryWindowKind { case panel, dialog, window, effect, media }

public protocol PlatformAuxiliaryWindow: PlatformWindow {
    var frame: CGRect { get }
    var isVisible: Bool { get }
    var content: PlatformHost? { get set }
    var minimumContentSize: CGSize { get set }
    var maximumContentSize: CGSize { get set }
    var aspectRatio: CGSize { get set }
    var isFloating: Bool { get set }
    var owner: PlatformWindow? { get set }
    var onClose: (() -> Void)? { get set }
    var onEscape: (() -> Void)? { get set }
    var onFrameChange: (() -> Void)? { get set }
    var onResizeEnd: (() -> Void)? { get set }
    var isManagedBySystem: Bool { get }
    func frameRect(forContentRect rect: CGRect) -> CGRect
    func contentRect(forFrameRect rect: CGRect) -> CGRect
    func setFrame(_ frame: CGRect)
    func glide(to frame: CGRect)
    func show(makingKey: Bool)
    func hide()
    func makeWay(for window: PlatformWindow, landing frame: CGRect, while isAwaited: @escaping () -> Bool, then show: @escaping () -> Void)
    func close()
    func drag(with event: PlatformInputEvent)
}

public extension PlatformAuxiliaryWindow {
    var aspectRatio: CGSize { get { CGSize() } set {} }
    var isManagedBySystem: Bool { false }
    func glide(to frame: CGRect) { setFrame(frame) }
    func makeWay(for window: PlatformWindow, landing frame: CGRect, while isAwaited: @escaping () -> Bool, then show: @escaping () -> Void) {
        glide(to: frame)
        hide()
        show()
    }
}

public extension Platform {
    static var auxiliaryWindow: ((_ kind: PlatformAuxiliaryWindowKind, _ contentRect: CGRect, _ title: String) -> PlatformAuxiliaryWindow?)?
}

public struct PlatformTypedTextRule: Equatable {
    public let limit: Int

    public init(limit: Int) { self.limit = limit }

    public func allows(_ replacement: String?, replacing count: Int, in text: String) -> Bool {
        guard let replacement else { return false }
        return replacement.rangeOfCharacter(from: .newlines) == nil && text.utf16.count - count + replacement.utf16.count <= limit
    }
}

public protocol PlatformTypedField: AnyObject {
    var host: PlatformHost { get }
    var text: String { get set }
    func focus()
    func setColors(text: PlatformColor, background: PlatformColor)
}

public extension PlatformApplication {
    func makeAuxiliaryWindow(_ kind: PlatformAuxiliaryWindowKind, contentRect: CGRect, title: String) -> PlatformAuxiliaryWindow? { Platform.auxiliaryWindow?(kind, contentRect, title) }
    func makeTypedField(label: String, rule: PlatformTypedTextRule, changed: @escaping (String) -> Void) -> PlatformTypedField? { nil }
}
