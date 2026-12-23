import Foundation
import PlatformServices

enum WindowsToastAction: String {
    case open
    case reply
    case dismiss

    func response(_ input: String?) -> PlatformNotificationResponse? {
        switch self {
        case .open:
            return .opened
        case .dismiss:
            return .dismissedWithButton
        case .reply:
            let text = input ?? ""
            return text.contains { !$0.isWhitespace } ? .replied(text) : nil
        }
    }
}

struct WindowsToastArguments {
    let group: String
    let tag: String
    let action: WindowsToastAction

    init(group: String, tag: String, action: WindowsToastAction) {
        self.group = group
        self.tag = tag
        self.action = action
    }

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let action = WindowsToastAction(rawValue: parts[2]) else { return nil }
        self.init(group: parts[0], tag: parts[1], action: action)
    }

    var text: String { "\(group).\(tag).\(action.rawValue)" }
}

public struct WindowsToast: Equatable {
    public static let sizeLimit = 5120
    public static let inputIdentifier = "text"

    private enum FieldLimit {
        static let heading = 300
        static let body = 2800
        static let control = 150
        static let picture = 400
    }

    public let tag: String
    public let group: String
    public let xml: String

    init(_ request: PlatformNotificationRequest, reply: PlatformNotificationReplyAction?, picture: URL?, tag: String, group: String, packagedSounds: [String: String]) {
        func arguments(_ action: WindowsToastAction) -> String { WindowsToastArguments(group: group, tag: tag, action: action).text }
        func button(_ title: String, _ action: WindowsToastAction, _ hint: String = "") -> String {
            "<action content=\"\(Self.escaped(title, limit: FieldLimit.control, attribute: true))\" arguments=\"\(arguments(action))\" activationType=\"background\"\(hint)/>"
        }
        let texts = [(request.title, FieldLimit.heading), (request.subtitle ?? "", FieldLimit.heading), (request.body, FieldLimit.body)]
            .map { Self.escaped($0.0, limit: $0.1) }.filter { !$0.isEmpty }.map { "<text>\($0)</text>" }
        let logo = picture.flatMap(Self.source).map { "<image placement=\"appLogoOverride\" hint-crop=\"circle\" src=\"\($0)\"/>" } ?? ""
        var actions: [String] = []
        if let reply = reply {
            let placeholder = Self.escaped(reply.placeholder, limit: FieldLimit.control, attribute: true)
            actions.append("<input id=\"\(Self.inputIdentifier)\" type=\"text\" placeHolderContent=\"\(placeholder)\"/>")
            actions.append(button(reply.buttonTitle, .reply, " hint-inputId=\"\(Self.inputIdentifier)\""))
        }
        if let title = request.dismissButtonTitle { actions.append(button(title, .dismiss)) }
        self.tag = tag
        self.group = group
        let content = "<toast launch=\"\(arguments(.open))\"><visual><binding template=\"ToastGeneric\">\(texts.joined())\(logo)</binding></visual>"
            + (actions.isEmpty ? "" : "<actions>\(actions.joined())</actions>")
        let audio = Self.audio(request.soundName, packagedSounds: packagedSounds, budget: Self.sizeLimit - content.utf8.count - "</toast>".utf8.count)
        xml = content + audio + "</toast>"
    }

    private static func audio(_ name: String?, packagedSounds: [String: String], budget: Int) -> String {
        guard let name else { return "<audio silent=\"true\"/>" }
        if name == PlatformNotificationRequest.defaultSoundName {
            return "<audio src=\"ms-winsoundevent:Notification.Default\"/>"
        }
        let fallback = "<audio src=\"ms-winsoundevent:Notification.IM\"/>"
        guard !name.isEmpty, let path = packagedSounds[name], path.utf8.count <= budget,
              !path.unicodeScalars.contains(where: { $0 == "\\" || $0 == ":" }),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0.last != "." && $0.last != " " }),
              ["aac", "flac", "m4a", "mp3", "wav", "wma"].contains((path as NSString).pathExtension.lowercased()),
              let encoded = path.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")) else { return fallback }
        let audio = "<audio src=\"ms-appx:///\(encoded)\"/>"
        return audio.utf8.count <= budget ? audio : fallback
    }

    static func source(_ picture: URL) -> String? {
        let text = picture.absoluteString.unicodeScalars.map(escaped).joined()
        return text.utf8.count <= FieldLimit.picture ? text : nil
    }

    private static func escaped(_ text: String, limit: Int, attribute: Bool = false) -> String {
        var result = ""
        for character in text {
            let piece = character.unicodeScalars.map { scalar in
                if attribute && scalar == "\t" { return "&#9;" }
                if attribute && scalar == "\n" { return "&#10;" }
                return escaped(scalar)
            }.joined()
            guard result.utf8.count + piece.utf8.count <= limit else { return result + "…" }
            result += piece
        }
        return result
    }

    private static func escaped(_ scalar: Unicode.Scalar) -> String {
        switch scalar {
        case "&": return "&amp;"
        case "<": return "&lt;"
        case ">": return "&gt;"
        case "\"": return "&quot;"
        case "\r": return "&#13;"
        case "\t", "\n": return String(scalar)
        case "\u{0}"..."\u{1F}", "\u{FFFE}", "\u{FFFF}": return ""
        default: return String(scalar)
        }
    }
}
