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

    enum richTextEditor {
        static var menuCopy: String { Localization.translate(key: "RichTextEditor.Menu.Copy", hash: 0x46c0869b3e354083) }
        static var menuCut: String { Localization.translate(key: "RichTextEditor.Menu.Cut", hash: 0x9441163631972e5b) }
        static var menuPaste: String { Localization.translate(key: "RichTextEditor.Menu.Paste", hash: 0xe3d1ec8718c9f330) }
        static var menuSelectAll: String { Localization.translate(key: "RichTextEditor.Menu.SelectAll", hash: 0x83f1548ca46687dc) }
    }

    enum voiceOver {
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
    }
}
