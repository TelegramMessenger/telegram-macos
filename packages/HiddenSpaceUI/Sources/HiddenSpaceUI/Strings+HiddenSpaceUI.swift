import Foundation
import Localization

enum L {
    enum hiddenChats {
        static var aboutCallsText: String { Localization.translate(key: "HiddenChats.About.CallsText", hash: 0x1b2542d4423b4287) }
        static var aboutCallsTitle: String { Localization.translate(key: "HiddenChats.About.CallsTitle", hash: 0x41c5acee994a1fbd) }
        static var aboutClosesText: String { Localization.translate(key: "HiddenChats.About.ClosesText", hash: 0xb305862723b12c0a) }
        static var aboutClosesTitle: String { Localization.translate(key: "HiddenChats.About.ClosesTitle", hash: 0x3649e167c7a16cce) }
        static var aboutDescription: String { Localization.translate(key: "HiddenChats.About.Description", hash: 0x3b6e23764c62bb3f) }
        static var aboutFooter: String { Localization.translate(key: "HiddenChats.About.Footer", hash: 0x4c7406cf59f172de) }
        static var aboutForgetText: String { Localization.translate(key: "HiddenChats.About.ForgetText", hash: 0x4c89d0e229f037cc) }
        static var aboutForgetTitle: String { Localization.translate(key: "HiddenChats.About.ForgetTitle", hash: 0x439347dd33b44fcf) }
        static var aboutOutOfSightText: String { Localization.translate(key: "HiddenChats.About.OutOfSightText", hash: 0x4b60855515a48851) }
        static var aboutOutOfSightTitle: String { Localization.translate(key: "HiddenChats.About.OutOfSightTitle", hash: 0x2eb893a60c00eb1a) }
        static var aboutPhraseText: String { Localization.translate(key: "HiddenChats.About.PhraseText", hash: 0x946a36506bd367d4) }
        static var aboutPhraseTitle: String { Localization.translate(key: "HiddenChats.About.PhraseTitle", hash: 0xb65264f1c00e53bb) }
        static var aboutSpacesText: String { Localization.translate(key: "HiddenChats.About.SpacesText", hash: 0xa7e14eddf84d89c4) }
        static var aboutSpacesTitle: String { Localization.translate(key: "HiddenChats.About.SpacesTitle", hash: 0xcf84b07cd2a910a3) }
        static var aboutThisMacText: String { Localization.translate(key: "HiddenChats.About.ThisMacText", hash: 0x76f15d9d1c766483) }
        static var aboutThisMacTitle: String { Localization.translate(key: "HiddenChats.About.ThisMacTitle", hash: 0x0c1f0768f1432610) }
        static var phraseChange: String { Localization.translate(key: "HiddenChats.Phrase.Change", hash: 0xb12f91371bd197e2) }
        static var phraseChangeInfo: String { Localization.translate(key: "HiddenChats.Phrase.ChangeInfo", hash: 0xd5ce87a6858de91d) }
        static var phraseCreateInfo: String { Localization.translate(key: "HiddenChats.Phrase.CreateInfo", hash: 0xb5b0db591fc1ab79) }
        static var phraseDelete: String { Localization.translate(key: "HiddenChats.Phrase.Delete", hash: 0x31d69f6991540993) }
        static func phraseLengthInfo(_ p1: Int) -> String { Localization.translate(key: "HiddenChats.Phrase.LengthInfo", hash: 0x1a309801a38e7dae, [p1]) }
        static var phraseNewPlaceholder: String { Localization.translate(key: "HiddenChats.Phrase.NewPlaceholder", hash: 0x110fa27468e6cd77) }
        static var phrasePlaceholder: String { Localization.translate(key: "HiddenChats.Phrase.Placeholder", hash: 0x90f912d63ec364c9) }
        static var phraseRepeatPlaceholder: String { Localization.translate(key: "HiddenChats.Phrase.RepeatPlaceholder", hash: 0xd072db8dafbd3bd2) }
        static var phraseSpaceHeader: String { Localization.translate(key: "HiddenChats.Phrase.SpaceHeader", hash: 0x892966d6532628b8) }
        static var phraseSpaceInfo: String { Localization.translate(key: "HiddenChats.Phrase.SpaceInfo", hash: 0x623f872d0ee8744e) }
        static var phraseTitle: String { Localization.translate(key: "HiddenChats.Phrase.Title", hash: 0xcdb8844b17795a7f) }
    }
}
