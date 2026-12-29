import Foundation
import Localization

enum L {
    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum edit {
        static var postSuggestionDateTitle: String { Localization.translate(key: "Edit.PostSuggestion.Date.Title", hash: 0xbc1028b4b7937b33) }
    }

    enum input {
        static var quoteCollapsed: String { Localization.translate(key: "Input.Quote.Collapsed", hash: 0x151552785cc0ecf7) }
        static var quoteExpanded: String { Localization.translate(key: "Input.Quote.Expanded", hash: 0x93080e173bf90266) }
    }

    enum modal {
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
    }

    enum voiceOver {
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
    }
}
