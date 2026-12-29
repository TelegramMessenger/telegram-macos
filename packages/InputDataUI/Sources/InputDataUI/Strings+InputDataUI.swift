import Foundation
import Localization

enum L {
    enum generalSettings {
        static var spellingCheckSpellingAutomatically: String { Localization.translate(key: "GeneralSettings.Spelling.CheckSpellingAutomatically", hash: 0xbff98b8164562d9e) }
        static var spellingCheckWhileTyping: String { Localization.translate(key: "GeneralSettings.Spelling.CheckWhileTyping", hash: 0x37c87621dc985e57) }
    }

    enum richTextEditor {
        static var menuCopy: String { Localization.translate(key: "RichTextEditor.Menu.Copy", hash: 0x46c0869b3e354083) }
        static var menuCut: String { Localization.translate(key: "RichTextEditor.Menu.Cut", hash: 0x9441163631972e5b) }
        static var menuIgnoreSpelling: String { Localization.translate(key: "RichTextEditor.Menu.IgnoreSpelling", hash: 0x3c817c1520de2db9) }
        static var menuLearnSpelling: String { Localization.translate(key: "RichTextEditor.Menu.LearnSpelling", hash: 0x68256bf1bed9851a) }
        static var menuPaste: String { Localization.translate(key: "RichTextEditor.Menu.Paste", hash: 0xe3d1ec8718c9f330) }
        static var menuSelectAll: String { Localization.translate(key: "RichTextEditor.Menu.SelectAll", hash: 0x83f1548ca46687dc) }
    }
}
