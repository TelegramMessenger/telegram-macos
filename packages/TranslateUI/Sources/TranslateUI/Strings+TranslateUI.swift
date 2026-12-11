import Foundation
import Localization

enum L {
    enum aiStyleModal {
        static var addAuthorLink: String { Localization.translate(key: "AIStyleModal.AddAuthorLink", hash: 0x60c41c53380a403b) }
        static var create: String { Localization.translate(key: "AIStyleModal.Create", hash: 0x23c385686817ebec) }
        static var deleteStyle: String { Localization.translate(key: "AIStyleModal.DeleteStyle", hash: 0x432fdc1a9460b3f1) }
        static var deleteStyleConfirm: String { Localization.translate(key: "AIStyleModal.DeleteStyleConfirm", hash: 0xb124dcf88a2b4043) }
        static var deleteStyleForAll: String { Localization.translate(key: "AIStyleModal.DeleteStyleForAll", hash: 0x468117aedcb7ebb8) }
        static var deleteStyleHeader: String { Localization.translate(key: "AIStyleModal.DeleteStyleHeader", hash: 0xf947dedd2b7196ad) }
        static var editStyleTitle: String { Localization.translate(key: "AIStyleModal.EditStyleTitle", hash: 0xef6a6d186cc74212) }
        static var instructionsPlaceholder: String { Localization.translate(key: "AIStyleModal.InstructionsPlaceholder", hash: 0x2848ba21a6f9f8f8) }
        static var namePlaceholder: String { Localization.translate(key: "AIStyleModal.NamePlaceholder", hash: 0x72c84c0de2d251cc) }
        static var newStyleTitle: String { Localization.translate(key: "AIStyleModal.NewStyleTitle", hash: 0x22dadf6702857b4a) }
        static func savedLimitPremium(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "AIStyleModal.SavedLimitPremium_other", pluralHashes: .init(zeroHolder: 0xae56e41bdce1bd8c, zero: 0xdc9fd9fa0727d105, one: 0x186fe2c9db6a1b9e, two: 0xe4fb619ec6660892, few: 0x1b5868d74f727b56, many: 0x7584a7fc9a2980d3, other: 0x71d155604435151b), [p1, p2]) }
        static func savedLimitReached(_ p1: Int) -> String { Localization.translate(key: "AIStyleModal.SavedLimitReached_other", pluralHashes: .init(zeroHolder: 0x4ec9b2b5003d558f, zero: 0xe1546af5840c750b, one: 0x57ccf66f35f969e0, two: 0xb78005684c6d98e8, few: 0x837ae5cbc1cbf2da, many: 0x3db1cf828f8cf790, other: 0xa9f7e4ec037da447), [p1]) }
    }

    enum aiStylePreview {
        static func addByAuthor(_ p1: String) -> String { Localization.translate(key: "AiStylePreview.AddByAuthor", hash: 0x8b94a1fd87c1c304, [p1]) }
        static var addNoAuthor: String { Localization.translate(key: "AiStylePreview.AddNoAuthor", hash: 0xf7210f5789c32a92) }
        static var addStyle: String { Localization.translate(key: "AiStylePreview.AddStyle", hash: 0xbbcb27e68ffebac5) }
        static var anotherExample: String { Localization.translate(key: "AiStylePreview.AnotherExample", hash: 0x8ecfd8016bb61f0d) }
        static var defaultDescription: String { Localization.translate(key: "AiStylePreview.DefaultDescription", hash: 0x72a4601fd77d781c) }
        static var exampleHeader: String { Localization.translate(key: "AiStylePreview.ExampleHeader", hash: 0x5dc7ff8f71ae1ba5) }
        static var labelAfter: String { Localization.translate(key: "AiStylePreview.LabelAfter", hash: 0x672ceee3ede22ee2) }
        static var labelBefore: String { Localization.translate(key: "AiStylePreview.LabelBefore", hash: 0xf7a10b00f394434f) }
        static var openLinkOnTelegram: String { Localization.translate(key: "AiStylePreview.OpenLinkOnTelegram", hash: 0xf36f0de999bf8297) }
    }

    enum chatHeader {
        static var toneNeutral: String { Localization.translate(key: "ChatHeader.Tone.Neutral", hash: 0x5129f6dde62bcad1) }
    }

    enum copyRestricted {
        static var channel: String { Localization.translate(key: "CopyRestricted.Channel", hash: 0x5c1ef280629e328f) }
        static var chat: String { Localization.translate(key: "CopyRestricted.Chat", hash: 0x2842cca075dd6a58) }
        static var group: String { Localization.translate(key: "CopyRestricted.Group", hash: 0x790db0039f35e3df) }
    }

    enum modal {
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
    }

    enum premium {
        static var limitIncrease: String { Localization.translate(key: "Premium.Limit.Increase", hash: 0x2627e3ce2b36254b) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum translate {
        static var aiEditor: String { Localization.translate(key: "Translate.AIEditor", hash: 0x12fc2b5d8dc4cd8e) }
        static var apply: String { Localization.translate(key: "Translate.Apply", hash: 0x9c4ee681cf4e21cb) }
        static var copyToClipboard: String { Localization.translate(key: "Translate.CopyToClipboard", hash: 0xb6987d495ba7bbf3) }
        static var dailyLimitInfo: String { Localization.translate(key: "Translate.DailyLimitInfo", hash: 0xba573d06c4588cf0) }
        static var dailyLimitReached: String { Localization.translate(key: "Translate.DailyLimitReached", hash: 0x1fc319697ea3611a) }
        static var emojify: String { Localization.translate(key: "Translate.Emojify", hash: 0xbaa66753c0d81ffa) }
        static func from(_ p1: String) -> String { Localization.translate(key: "Translate.From", hash: 0x960ac490e7632da5, [p1]) }
        static var languageAuto: String { Localization.translate(key: "Translate.Language.auto", hash: 0xcc31019ef25e783a) }
        static var modalControllerSavedStyle: String { Localization.translate(key: "Translate.ModalController.SavedStyle", hash: 0x1d84cf98ad0bc181) }
        static var original: String { Localization.translate(key: "Translate.Original", hash: 0xb4f40bfc7243fe22) }
        static var result: String { Localization.translate(key: "Translate.Result", hash: 0xa9c6985d3e396f4b) }
        static var selectStyle: String { Localization.translate(key: "Translate.SelectStyle", hash: 0x716aac124433e9e0) }
        static var showMore: String { Localization.translate(key: "Translate.ShowMore", hash: 0x22d2d305f6cdb30d) }
        static var styleBiblical: String { Localization.translate(key: "Translate.Style.Biblical", hash: 0x2232a9b904f15869) }
        static var styleFormal: String { Localization.translate(key: "Translate.Style.Formal", hash: 0x41d7b21ed5103b04) }
        static var stylePosh: String { Localization.translate(key: "Translate.Style.Posh", hash: 0xa04b6600c00739b4) }
        static var styleSavage: String { Localization.translate(key: "Translate.Style.Savage", hash: 0xf40455084534b89f) }
        static var styleShort: String { Localization.translate(key: "Translate.Style.Short", hash: 0xf910a97cf5a20342) }
        static var tabFix: String { Localization.translate(key: "Translate.TabFix", hash: 0x6265f31d5714d09f) }
        static var tabStyle: String { Localization.translate(key: "Translate.TabStyle", hash: 0x448556f48b7c0ae5) }
        static var tabTranslate: String { Localization.translate(key: "Translate.TabTranslate", hash: 0x79311bc1f6ab7c44) }
        static var title: String { Localization.translate(key: "Translate.Title", hash: 0xddd521efd07f0a4a) }
        static func to(_ p1: String) -> String { Localization.translate(key: "Translate.To", hash: 0xed8923798ed3a02b, [p1]) }
        static var tone: String { Localization.translate(key: "Translate.Tone", hash: 0xf981c47909cf20d2) }
        static var translateEntireChat: String { Localization.translate(key: "Translate.TranslateEntireChat", hash: 0x1385241043e6f669) }
    }

    enum translateModal {
        static var controllerAlwaysUse: String { Localization.translate(key: "TranslateModal.Controller.AlwaysUse", hash: 0x03a54797ab36cdd3) }
        static var controllerAlwaysUseInfo: String { Localization.translate(key: "TranslateModal.Controller.AlwaysUseInfo", hash: 0xf8b2c08756714f88) }
        static var create: String { Localization.translate(key: "TranslateModal.Create", hash: 0xd945a217b025c415) }
        static var deleteStyle: String { Localization.translate(key: "TranslateModal.DeleteStyle", hash: 0x14e9492abf324a0c) }
        static var deleteStyleConfirm: String { Localization.translate(key: "TranslateModal.DeleteStyleConfirm", hash: 0xbe300c2252b31850) }
        static var deleteStyleForAll: String { Localization.translate(key: "TranslateModal.DeleteStyleForAll", hash: 0x6d434ca7b5be0c03) }
        static var deleteStyleHeader: String { Localization.translate(key: "TranslateModal.DeleteStyleHeader", hash: 0x7f7bdba012ef8ea9) }
        static var editStyle: String { Localization.translate(key: "TranslateModal.EditStyle", hash: 0x3d186d54027d9651) }
        static var promptPlaceholder: String { Localization.translate(key: "TranslateModal.PromptPlaceholder", hash: 0x4e7d56718b4afe6c) }
        static var promptStyle: String { Localization.translate(key: "TranslateModal.PromptStyle", hash: 0xaabc54ea020d7238) }
        static var shareStyle: String { Localization.translate(key: "TranslateModal.ShareStyle", hash: 0xc16cbf9800992fc5) }
        static func styleByAuthor(_ p1: String) -> String { Localization.translate(key: "TranslateModal.StyleByAuthor", hash: 0x9bcfc371e5a83f30, [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonChooseIcon: String { Localization.translate(key: "VoiceOver.Common.ChooseIcon", hash: 0x2caf76f141d0e806) }
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
    }
}
