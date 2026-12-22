import LoomCore
import Postbox
import TelegramCore
import RichTextEditorCore

struct ChatRichTextButtonDraft: Equatable {
    let action: ButtonAction

    var profileId: PeerId? {
        guard case let .userProfile(raw) = action, raw > 0 else { return nil }
        let bits = UInt64(raw)
        guard (bits >> 32) & 7 == 0 else { return nil }
        let userId = Int64(((bits >> 35) << 32) | (bits & 0xffffffff))
        guard userId > 0, userId < (1 << 52) else { return nil }
        let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(userId))
        return id.toInt64() == raw ? id : nil
    }

    @available(macOS 12, *)
    static func fields(_ button: ButtonRef, block: Bool, delete: Bool) -> [String: Value] {
        let color = RichTextButtonPreview.colors.first { $0.value == button.color }?.key
        var fields: [String: Value] = ["label": .string(button.labelText), "isBlockPill": .bool(block), "showsDelete": .bool(delete), "isLink": .bool(button.isLink), "color": color.map(Value.string) ?? .null]
        switch button.action {
        case let .url(url): fields["actionKind"] = "url"; fields["actionText"] = .string(url)
        case let .copyText(text): fields["actionKind"] = "copyText"; fields["actionText"] = .string(text)
        case .userProfile:
            fields["actionKind"] = "userProfile"
            fields["profileId"] = .string(Self(action: button.action).profileId.map { String($0.toInt64()) } ?? "")
        case .disabled: fields["actionKind"] = "disabled"
        case .unsupported: fields["actionKind"] = "unsupported"
        }
        return fields
    }

    @available(macOS 12, *)
    static func applying(_ result: Value, to initial: ButtonRef) -> ButtonRef? {
        guard case let .record(fields) = result else { return nil }
        var button = initial
        if let label = fields["label"]?.asString, label != initial.labelText { button.label = label.isEmpty ? [] : [TextRun(text: label)] }
        let text = fields["actionText"]?.asString ?? ""
        switch fields["actionKind"]?.asString {
        case "url": button.action = .url(text)
        case "copyText": button.action = .copyText(text)
        case "disabled": button.action = .disabled
        case "userProfile":
            if let id = fields["profileId"]?.asString.flatMap(Int64.init), let valid = Self(action: .userProfile(peerId: id)).profileId {
                button.action = .userProfile(peerId: valid.toInt64())
            }
        default: break
        }
        if let style = fields["style"]?.asString {
            if style == "link" { button.isLink = true }
            else if style == "none" || RichTextButtonPreview.colors[style] != nil {
                button.isLink = false
                button.color = RichTextButtonPreview.colors[style]
            }
        }
        return button
    }
}
