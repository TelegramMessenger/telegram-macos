import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientKeyboard {
    static let height: CGFloat = 34
    static let gap: CGFloat = 2
    private static let fills = ["success": "palette.greenUI", "danger": "palette.redUI", "primary": "palette.accent"]

    struct Key {
        let row: Int
        let column: Int
        let frame: CGRect
        let title: String
        let button: ReplyMarkupButton
    }

    static func latest(_ messages: [Message], in place: PeerAndThreadId) -> Message? {
        messages.first { $0.visibleButtonKeyboardMarkup != nil && (place.threadId == nil || $0.threadId == place.threadId) }
    }

    static func inline(_ message: Message) -> [[ReplyMarkupButton]] {
        guard let markup = message.attributes.lazy.compactMap({ $0 as? ReplyMarkupMessageAttribute }).first, markup.flags.contains(.inline) else { return [] }
        return markup.rows.map(\.buttons).filter { !$0.isEmpty }
    }

    static func height(_ rows: Int) -> CGFloat { rows > 0 ? CGFloat(rows) * height + CGFloat(rows - 1) * gap : 0 }

    static func keys(_ rows: [[ReplyMarkupButton]], in frame: CGRect) -> [Key] {
        rows.enumerated().flatMap { row, buttons -> [Key] in
            let single = floor((frame.width - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count))
            return buttons.enumerated().map { column, button in
                let x = CGFloat(column) * (single + gap), width = column == buttons.count - 1 ? frame.width - x : single
                return Key(row: row, column: column, frame: CGRect(x: frame.minX + x, y: frame.minY + CGFloat(row) * (height + gap), width: width, height: height),
                           title: button.title.isEmpty ? "\u{2800}" : button.title, button: button)
            }
        }
    }

    static func works(_ action: ReplyMarkupButtonAction) -> Bool {
        switch action {
        case .text, .url, .urlAuth, .requestPhone, .switchInline, .openUserProfile, .copyText, .openWebApp: return true
        case let .callback(requiresPassword, _): return !requiresPassword
        case .requestMap, .payment, .setupPoll, .openWebView, .requestPeer, .disabled: return false
        }
    }

    static func icon(_ action: ReplyMarkupButtonAction) -> String? {
        switch action {
        case .url, .urlAuth: return "Icon_InlineBotUrl"
        case .switchInline: return "Icon_InlineBotShare"
        case .openUserProfile: return "Icon_InlineBotProfile"
        case .openWebApp, .openWebView: return "Icon_InlineBotWeb"
        case .copyText: return "Icon_InlineBotCopy"
        default: return nil
        }
    }

    private static func style(_ button: ReplyMarkupButton) -> String? {
        switch button.style?.color {
        case .success: return "success"
        case .danger: return "danger"
        case .primary: return "primary"
        case nil: return nil
        }
    }

    static func fill(_ button: ReplyMarkupButton) -> String? { style(button).flatMap { fills[$0] } }

    static func panel(_ rows: [[ReplyMarkupButton]], revision: String, width: CGFloat) -> Value {
        let ink = { (token: String) -> Value in ["token": .string(token)] }
        let names = ["url": "Url", "share": "Share", "profile": "Profile", "webapp": "Web", "copy": "Copy"]
        let content: [Value] = rows.map { buttons in
            .list(buttons.map { button in
                var fields: [String: Value] = ["title": .string(button.title), "action": .string(name(button.action))]
                if let style = style(button) { fields["style"] = .string(style) }
                return .record(LoomRecord(fields))
            })
        }
        return ["width": .double(Double(width)), "scale": 2, "revision": .string(revision), "content": [
            "rows": .list(content), "styles": .record(LoomRecord(fills.mapValues(ink))), "track": ink("surface"), "text": ink("text"),
            "icons": .record(LoomRecord(names.mapValues { _ in ["width": 8, "height": 8] })), "iconPrefix": "client.key.",
        ]]
    }

    private static func name(_ action: ReplyMarkupButtonAction) -> String {
        switch action {
        case .url, .urlAuth: return "url"
        case .switchInline: return "switchInline"
        case .openUserProfile: return "openUserProfile"
        case .openWebApp: return "openWebApp"
        case .openWebView: return "openWebView"
        case .copyText: return "copyText"
        default: return "text"
        }
    }
}
