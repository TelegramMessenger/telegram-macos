import AppKit

enum EnginePeer {
    typealias Id = Int64
}

struct TelegramComposeAIMessageMode {
    struct CloudStyle: Equatable {
        enum Reference: Hashable {
            case standard(String)
            case custom(Int64, Int64)
            case slug(String)
        }
    }
}

enum TranslationTone {
    case neutral
}

enum InstantPage: Equatable {}

struct ChatAIEditorSettings {
    init(kind: TranslateTabMode, language: String? = nil, emojify: Bool = false, style: TelegramComposeAIMessageMode.CloudStyle.Reference? = nil) {}
}

struct MessageTextEntity: Equatable {
    enum Kind: Equatable {
        case Bold, Italic, Strikethrough, Underline, Code, Pre, Spoiler, Url, Email, TextUrl, Mention, TextMention, BotCommand, Hashtag, BankCard, PhoneNumber, TonAddress, Other
        case CustomEmoji(Int64, Int64)
    }

    var type: Kind
    var range: Range<Int>
}

protocol AccountContextProtocol {
    var appConfiguration: ConfigurationContext.Configuration { get }
}

struct ConfigurationContext: AccountContextProtocol {
    struct Configuration {
        var data: [String: Any]?
    }

    var appConfiguration = Configuration()
}

class Peer {
    var isGroup = false
    var isSupergroup = false
}

final class TelegramUser: Peer {}

struct TelegramPresentationTheme: Equatable {
    struct Fonts {
        func normal(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size) }
        func medium(_ size: CGFloat) -> NSFont { NSFont.systemFont(ofSize: size, weight: .medium) }
    }

    struct Colors {
        let listGrayText = NSColor.gray
        let accent = NSColor.blue
        let text = NSColor.black
    }

    var fonts: Fonts { Fonts() }
    var colors: Colors { Colors() }
}

enum FontSize {
    static let text: CGFloat = 13
}

class FixtureSession {
    var state = TranslateLegacyState(text: "Hello", textEntities: [], to: "en", fromIsRevealed: false, toIsRevealed: true)
    let theme = TelegramPresentationTheme()
    var standaloneOriginal: TranslateStandaloneOriginalText?
    var context = ConfigurationContext()
    var isInputMode = false
    var dismissOnly = true
    var onSend: (() -> Void)?
    var translateEntireChatCallback: (() -> Void)?
    var richPage: Bool?
    var alwaysUsePeerId: Int64?
    var translatedRichRevision = 0

    func fromFitsCollapsed(width: CGFloat) -> Bool { false }
}
