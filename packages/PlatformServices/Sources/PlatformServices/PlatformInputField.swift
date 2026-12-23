import Foundation

public struct PlatformInputFieldStyle {
    public var font: AnyObject
    public var alignment: PlatformTextAlignment
    public var background, text, caret, link: PlatformColor
    public var isOpaque: Bool

    public init(font: AnyObject, alignment: PlatformTextAlignment, background: PlatformColor, isOpaque: Bool, text: PlatformColor, caret: PlatformColor, link: PlatformColor) {
        (self.font, self.alignment, self.background, self.isOpaque) = (font, alignment, background, isOpaque)
        (self.text, self.caret, self.link) = (text, caret, link)
    }
}

public protocol PlatformInputFieldHost: AnyObject {
    var allowsFieldEditing: Bool { get }
    var fieldCharacterLimit: Int32 { get }
    func allowsFieldReplacement(_ text: String) -> Bool
    func submitField(_ event: PlatformInputEvent?) -> Bool
    func fieldTextChanged(_ text: String)
    func fieldSelectionChanged(_ range: NSRange)
    func fieldReachedLimit()
}

public protocol PlatformInputField: AnyObject {
    var host: PlatformInputFieldHost? { get set }
    var surface: AnyObject { get }
    var focusTarget: AnyObject { get }
    var text: String { get }
    var selection: NSRange { get set }
    var focusedSelection: NSRange? { get }
    var isComposing: Bool { get }
    var isEditable: Bool { get set }
    var maximumHeight: CGFloat { get set }
    func write(_ text: String, movesCaretToEnd: Bool)
    func apply(_ style: PlatformInputFieldStyle)
    func applyInk(_ style: PlatformInputFieldStyle)
    func setPlaceholder(_ text: NSAttributedString)
    func inkBounds(in container: AnyObject) -> CGRect?
    func focus(selecting range: NSRange)
    func shake(selectsText: Bool, beeps: Bool)
    func remove()
}

public protocol PlatformInputFields: AnyObject {
    init()
    func makeField(isSecure: Bool, size: CGSize, maximumHeight: CGFloat?) -> PlatformInputField
    func drawSecureField(_ text: String, placeholder: NSAttributedString, style: PlatformInputFieldStyle, size: CGSize, in context: AnyObject)
    func drawPlaceholder(_ text: NSAttributedString, frame: CGRect, in context: AnyObject)
    func drawLines(_ lines: [(line: AnyObject, position: CGPoint)], at origin: CGPoint, smoothsFonts: Bool, in context: AnyObject)
    func plainAdvances(of font: AnyObject) -> [CGFloat]
}

public extension Platform {
    static var inputFields: PlatformInputFields? = {
        #if canImport(ObjectiveC)
        return (NSClassFromString("TGPlatformInputFields") as? PlatformInputFields.Type)?.init()
        #else
        return nil
        #endif
    }()
}
