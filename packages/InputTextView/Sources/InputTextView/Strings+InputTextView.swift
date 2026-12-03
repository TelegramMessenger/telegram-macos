import Foundation
import Localization

enum L {
    enum input {
        static var quoteCollapsed: String { Localization.translate(key: "Input.Quote.Collapsed", hash: 0x151552785cc0ecf7) }
        static var quoteExpanded: String { Localization.translate(key: "Input.Quote.Expanded", hash: 0x93080e173bf90266) }
    }

    enum voiceOver {
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
    }
}
