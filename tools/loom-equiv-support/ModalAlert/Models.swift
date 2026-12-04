import AppKit
import LoomCore

final class TelegramPresentationTheme {
    struct Colors {
        struct Parent {
            var isMonochrome: Bool
        }

        let parent: Parent
        let isDark: Bool
        let darkGrayText = NSColor(srgbRed: 0.4, green: 0.35, blue: 0.5, alpha: 1)
        let redUI = NSColor(srgbRed: 0.85, green: 0.16, blue: 0.2, alpha: 1)
        let text = NSColor.black
        let accent = NSColor.blue
        var grayText: NSColor { darkGrayText }
    }

    let colors: Colors

    init(monochrome: Bool = false, dark: Bool = false) {
        colors = Colors(parent: Colors.Parent(isMonochrome: monochrome), isDark: dark)
    }
}

let theme = TelegramPresentationTheme()
let presentation = theme

extension CGFloat {
    static let text: CGFloat = 13
}

extension NSFont {
    static func normal(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size) }
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
    static func bold(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }
}

extension String {
    var nsstring: NSString { self as NSString }
}

enum TextInputAttributes {
    static let spoiler = NSAttributedString.Key("Attribute__Spoiler")
}

struct LinkHooks {
    static let shared = LinkHooks()
    func markdownLink(_ value: String) -> String { value }
    func externalLink(_ value: String, _ confirm: Bool) -> String { value }
}

protocol AccountContextProtocol { var account: NSObject { get } }

struct Context: AccountContextProtocol {
    let account = NSObject()
}

struct Peer {
    let id: Int
    let displayTitle: String
}

protocol AlertsPeerAvatarSource {
    func replacePeers(_ peers: [Peer])
    func imageName(for id: Int) -> String?
}

struct Avatars: AlertsPeerAvatarSource {
    func replacePeers(_ peers: [Peer]) {}
    func imageName(for id: Int) -> String? { "avatar:\(id)" }
}

struct AlertsUIHooks {
    static let shared = AlertsUIHooks()
    func makePeerAvatarSource(_ account: NSObject) -> any AlertsPeerAvatarSource { Avatars() }
}

extension ModalAlertData {
    struct LoomRegion {}
}

public enum ModalAlertExample: String, CaseIterable {
    case empty, oneMandatory, severalOptions, attributedInfo, emptyConfirmation, unknownAlignment
    case monochromeDay, monochromeNight, destructiveCustomBackground, destructiveColorTheme
    case longPrimary, longSecondary, transfer, plainField, bothFields, richField, hiddenRichField, legacyFooter, legacyFooterWithPlainField

    public func record(long: String, rtl: String) -> Value {
        var data = ModalAlertData(info: "Continue?", ok: "OK")
        var appearance = theme
        var layout: ModalAlertData.Layout?
        let context = Context()
        let linked = NSAttributedString(string: rtl, attributes: [.link: "target", .underlineStyle: 1])
        let footer = ModalAlertData.Footer(id: "footer", loom: .init())
        let field = ModalAlertData.Field(id: "field", context: context, placeholder: "Name", limit: 70, emoji: true, text: rtl, entities: [["type": "bold", "offset": 0, "length": 2]]) { _, _ in }

        switch self {
        case .empty:
            data.info = ""
            data.ok = ""
        case .oneMandatory:
            data.options = [.init(string: "[Terms](terms)", isSelected: false, mandatory: true)]
            data.description = .init(string: "Available", onlyWhenEnabled: true)
        case .severalOptions:
            data.info = "Read [Details](about) and **confirm**."
            data.alignment = .left
            data.options = [
                .init(string: "All", isSelected: true, uncheckEverything: true),
                .init(string: "", isSelected: false),
                .init(string: rtl, isSelected: true, mandatory: true),
            ]
            data.description = .init(string: "Read [Terms](terms)", onlyWhenEnabled: true)
            data.disclaimer = "This choice is final"
            data.footerNote = .init(text: linked, top: 3.5, bottom: 8, alignment: .left)
        case .attributedInfo:
            data.attributedInfo = linked
            data.info = "[Ignored](ignored)"
            data.alignment = .right
            data.footerNote = .init(text: linked, verticalInset: 6)
        case .unknownAlignment:
            let alignment = NSTextAlignment(rawValue: 99) ?? .natural
            data.alignment = alignment
            data.footerNote = .init(text: linked, top: 2, bottom: 3, alignment: alignment)
        case .emptyConfirmation:
            data.attributedInfo = NSAttributedString(string: "")
            data.mode = .confirm(text: "", isThird: true)
        case .monochromeDay, .monochromeNight, .destructiveCustomBackground, .destructiveColorTheme:
            appearance = TelegramPresentationTheme(monochrome: self != .destructiveColorTheme, dark: self == .monochromeNight)
            data.isDestructive = self != .monochromeDay
            layout = .init(horizontalInset: 20, usesFullHeaderInset: self != .destructiveColorTheme)
            data.mode = .confirm(text: rtl, isThird: false)
            data.stacksButtons = true
            if self == .destructiveCustomBackground {
                data.backgroundColor = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)
            }
        case .longPrimary, .longSecondary:
            data.ok = self == .longPrimary ? long : "OK"
            data.mode = .confirm(text: self == .longSecondary ? long : rtl, isThird: self == .longPrimary)
            data.usesExactWidePrimaryActionWidth = true
            data.alignment = .justified
            data.footerNote = .init(text: linked, top: 1, bottom: 2, alignment: .right)
        case .transfer:
            data.header = .init(id: "transfer", context: context, fromPeer: Peer(id: 1, displayTitle: rtl), toPeer: Peer(id: 2, displayTitle: long))
            data.alignment = .natural
            data.footerNote = .init(text: linked, top: 0, bottom: 0, alignment: .natural)
        case .plainField:
            var blank = field
            blank.text = ""
            data.footerField = blank
        case .bothFields, .richField, .legacyFooter, .legacyFooterWithPlainField, .hiddenRichField:
            data.header = .init(id: "header", loom: .init())
            data.footer = self == .hiddenRichField ? nil : footer
            data.footer1 = footer
            data.footer1Field = field
            if self == .hiddenRichField {
                data.footerNote = .init(text: linked, verticalInset: 2)
            }
            if self == .bothFields || self == .legacyFooterWithPlainField {
                var plain = field
                plain.text = "Plain field wins"
                data.footerField = plain
            }
        }

        let session = ModalAlertLoomLibrary.Session(data: data, presentation: appearance, layout: layout, onDeinit: nil)
        session.supportsField = self != .legacyFooter && self != .legacyFooterWithPlainField
        return session.makeRecord()
    }
}
