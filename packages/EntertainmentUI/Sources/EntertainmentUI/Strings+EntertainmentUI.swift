import Foundation
import Localization

enum L {
    enum chat {
        static var contextAddFavoriteSticker: String { Localization.translate(key: "Chat.Context.AddFavoriteSticker", hash: 0x14d7e70db95d6440) }
        static func contextFavoriteGifsLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Info", hash: 0x038dce3abaeb7ad8, [p1]) }
        static var contextFavoriteGifsLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Title", hash: 0x0a8487e6086efd15) }
        static func contextFavoriteStickersLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteStickers.Limit.Info", hash: 0xea46a87a77cfd534, [p1]) }
        static var contextFavoriteStickersLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteStickers.Limit.Title", hash: 0x9b1682a2529daadb) }
        static var contextGifAdded: String { Localization.translate(key: "Chat.Context.Gif.Added", hash: 0x881d7b951bd25f78) }
        static var contextGifRemoved: String { Localization.translate(key: "Chat.Context.Gif.Removed", hash: 0xcb127973470856ba) }
        static var contextReactionQuick: String { Localization.translate(key: "Chat.Context.Reaction.Quick", hash: 0xd4bb0a8734094ba8) }
        static var contextRemoveFavoriteSticker: String { Localization.translate(key: "Chat.Context.RemoveFavoriteSticker", hash: 0x1b5554168e86fa5e) }
        static var contextSaveMedia: String { Localization.translate(key: "Chat.Context.SaveMedia", hash: 0x24abf6b7fece6c3a) }
        static var contextStickerAddedToFavorites: String { Localization.translate(key: "Chat.Context.Sticker.AddedToFavorites", hash: 0xa5d056aaa9d47cd3) }
        static var contextStickerRemovedFromFavorites: String { Localization.translate(key: "Chat.Context.Sticker.RemovedFromFavorites", hash: 0xb955ceddae843b91) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var sendScheduledMessage: String { Localization.translate(key: "Chat.Send.ScheduledMessage", hash: 0xf6f884a5de399184) }
        static var sendWithoutSound: String { Localization.translate(key: "Chat.Send.WithoutSound", hash: 0xa4e9d0ea67db6ab5) }
    }

    enum context {
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
        static var viewEmojiSet: String { Localization.translate(key: "Context.ViewEmojiSet", hash: 0xdc5a1dfe1e963442) }
        static var viewStickerSet: String { Localization.translate(key: "Context.ViewStickerSet", hash: 0x051d2fb6be83761d) }
    }

    enum customStatus {
        static func expires(_ p1: String) -> String { Localization.translate(key: "CustomStatus.Expires", hash: 0xb0845acf1e35d8b0, [p1]) }
        static var expiresPromo: String { Localization.translate(key: "CustomStatus.Expires.Promo", hash: 0x358b8885a05aff17) }
        static func menuTimer(_ p1: String) -> String { Localization.translate(key: "CustomStatus.Menu.Timer", hash: 0x210878f71f32b35b, [p1]) }
    }

    enum emoji {
        static var activityAndSport: String { Localization.translate(key: "Emoji.ActivityAndSport", hash: 0x9a286cd39827e3fc) }
        static var animalsAndNature: String { Localization.translate(key: "Emoji.AnimalsAndNature", hash: 0xfbd91981399f8333) }
        static var collectibles: String { Localization.translate(key: "Emoji.Collectibles", hash: 0x92236fc793cb1693) }
        static var contextRemove: String { Localization.translate(key: "Emoji.Context.Remove", hash: 0xdb79d4c984fc7bc6) }
        static var contextSetStatus: String { Localization.translate(key: "Emoji.Context.SetStatus", hash: 0xf956b0dec5ea139a) }
        static var contextSetStatusSuccess: String { Localization.translate(key: "Emoji.Context.SetStatus.Success", hash: 0x34bbf112a7c95df5) }
        static var flags: String { Localization.translate(key: "Emoji.Flags", hash: 0xf496cb7bca359da9) }
        static var foodAndDrink: String { Localization.translate(key: "Emoji.FoodAndDrink", hash: 0x117aca6017dc56b6) }
        static var objects: String { Localization.translate(key: "Emoji.Objects", hash: 0xc64a72b1ed9d5863) }
        static var recent: String { Localization.translate(key: "Emoji.Recent", hash: 0x53ed0764fe29eb1b) }
        static var recentNew: String { Localization.translate(key: "Emoji.RecentNew", hash: 0x8f0a0698f1b3a404) }
        static var searchAnimatedEmoji: String { Localization.translate(key: "Emoji.Search.AnimatedEmoji", hash: 0xdf02303f15ad1c98) }
        static var searchEmoji: String { Localization.translate(key: "Emoji.Search.Emoji", hash: 0x849f4340b78665e0) }
        static var smilesAndPeople: String { Localization.translate(key: "Emoji.SmilesAndPeople", hash: 0x3558ab8a054f681c) }
        static var symbols: String { Localization.translate(key: "Emoji.Symbols", hash: 0xfce239e1cc24f72a) }
        static var travelAndPlaces: String { Localization.translate(key: "Emoji.TravelAndPlaces", hash: 0x65192538366142a6) }
    }

    enum emojiPack {
        static var add: String { Localization.translate(key: "EmojiPack.Add", hash: 0xffb09be2c7e333e8) }
        static func add1(_ p1: Int) -> String { Localization.translate(key: "EmojiPack.Add1_other", pluralHashes: .init(zeroHolder: 0xdf9089f2f6f1eb29, zero: 0x2f1d9c8af4b6e96d, one: 0x71e70b1bdf44f1f7, two: 0x400cef561ff524df, few: 0x390769e26d4fbffc, many: 0x10e12675d7b20cb3, other: 0x0047fa93b087007e), [p1]) }
        static var added: String { Localization.translate(key: "EmojiPack.Added", hash: 0x32e38fc4bedfac3a) }
        static var premiumAlert: String { Localization.translate(key: "EmojiPack.PremiumAlert", hash: 0x112be67b99a3080d) }
        static var restore: String { Localization.translate(key: "EmojiPack.Restore", hash: 0x9d885e26d86fdd6a) }
        static func setsAdd(_ p1: Int) -> String { Localization.translate(key: "EmojiPack.Sets.Add_other", pluralHashes: .init(zeroHolder: 0xc29baa374640a526, zero: 0xb475564803282165, one: 0xd84a11b7cce1db19, two: 0x24a902bd7f824c5d, few: 0xab918f6868c8a5df, many: 0xe5b94969cb92ac40, other: 0xd337d6dc80b8d360), [p1]) }
        static var unlock: String { Localization.translate(key: "EmojiPack.Unlock", hash: 0xe8d76ad7d66ce471) }
    }

    enum emojiSection {
        static var groupEmoji: String { Localization.translate(key: "EmojiSection.GroupEmoji", hash: 0x375f2a76e7c0e31f) }
    }

    enum emojies {
        static var messageEffectsTitle: String { Localization.translate(key: "Emojies.MessageEffects.Title", hash: 0x486ac287fd5fc133) }
    }

    enum entertainment {
        static var emojiNew: String { Localization.translate(key: "Entertainment.Emoji.New", hash: 0xfb3711665d68a1a4) }
        static var gifNew: String { Localization.translate(key: "Entertainment.GIF.New", hash: 0x70c139d72518623d) }
        static var stickersNew: String { Localization.translate(key: "Entertainment.Stickers.New", hash: 0xf6ba6a71e247f427) }
    }

    enum gif {
        static var keyboardAddCaption: String { Localization.translate(key: "Gif.Keyboard.AddCaption", hash: 0x59b7a0284166c447) }
    }

    enum gifsPane {
        static var trending: String { Localization.translate(key: "GifsPane.Trending", hash: 0xf2b92c37d8e7dc1b) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextRemoveGif: String { Localization.translate(key: "Message.Context.RemoveGif", hash: 0x7c4c3fb25d5b93f9) }
        static var contextSaveGif: String { Localization.translate(key: "Message.Context.SaveGif", hash: 0x5a7e235501d7e27f) }
    }

    enum modal {
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var share: String { Localization.translate(key: "Modal.Share", hash: 0xf70fa54a581bb2f4) }
    }

    enum reactions {
        static var popular: String { Localization.translate(key: "Reactions.Popular", hash: 0x08391b1aee365e8a) }
        static var recentlyUsed: String { Localization.translate(key: "Reactions.RecentlyUsed", hash: 0x04117bec2a14574f) }
    }

    enum requestJoin {
        static func listSearchEmpty(_ p1: String) -> String { Localization.translate(key: "RequestJoin.List.SearchEmpty", hash: 0x380c25550cde054d, [p1]) }
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum search {
        static var removeFromRecent: String { Localization.translate(key: "Search.RemoveFromRecent", hash: 0x7c8f66fc6e0372d1) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum stickerPack {
        static func add1(_ p1: Int) -> String { Localization.translate(key: "StickerPack.Add1_other", pluralHashes: .init(zeroHolder: 0x12dae4eb61c686ad, zero: 0xa146982f2afe7f64, one: 0x951fac95fb927951, two: 0x2f0842d9dfb4ce7f, few: 0x01e3da95a9cd750b, many: 0x04671448e14bacda, other: 0xdaa8bf79178caf50), [p1]) }
        static var editingAddToSet: String { Localization.translate(key: "StickerPack.Editing.AddToSet", hash: 0xe384481ddc0d60e2) }
        static var editingNamePlaceholder: String { Localization.translate(key: "StickerPack.Editing.NamePlaceholder", hash: 0xacaba15193555340) }
        static var editingNewSet: String { Localization.translate(key: "StickerPack.Editing.NewSet", hash: 0x9d87ab4a94cbce3d) }
        static var editingNewSetText: String { Localization.translate(key: "StickerPack.Editing.NewSetText", hash: 0xd3ac4e85df97c291) }
        static var editingSendSticker: String { Localization.translate(key: "StickerPack.Editing.SendSticker", hash: 0x9159df9fbec6b473) }
        static var editingSetFull: String { Localization.translate(key: "StickerPack.Editing.SetFull", hash: 0x19eee38e5c509abb) }
        static func editingStickerAdded(_ p1: String) -> String { Localization.translate(key: "StickerPack.Editing.StickerAdded", hash: 0xdcfeff9dca256fe0, [p1]) }
        static var previewModalControllerAddExistingSticker: String { Localization.translate(key: "StickerPack.PreviewModalController.AddExistingSticker", hash: 0x5ed0e3d8ff99445b) }
        static var previewModalControllerAddSticker: String { Localization.translate(key: "StickerPack.PreviewModalController.AddSticker", hash: 0xc4a2a3f1fd5c096f) }
        static var previewModalControllerCreateSticker: String { Localization.translate(key: "StickerPack.PreviewModalController.CreateSticker", hash: 0xe233fc79afef3d16) }
        static var previewModalControllerDeleteForEveryone: String { Localization.translate(key: "StickerPack.PreviewModalController.DeleteForEveryone", hash: 0xdbf5871eec337178) }
        static var previewModalControllerDeleteSetHeader: String { Localization.translate(key: "StickerPack.PreviewModalController.DeleteSetHeader", hash: 0xf19aa7d8a4a93288) }
        static var previewModalControllerDeleteSetInfo: String { Localization.translate(key: "StickerPack.PreviewModalController.DeleteSetInfo", hash: 0x50c2e625ce20ad50) }
        static var previewModalControllerEditName: String { Localization.translate(key: "StickerPack.PreviewModalController.EditName", hash: 0xd1530534b047d4d7) }
        static var previewModalControllerEditNameText: String { Localization.translate(key: "StickerPack.PreviewModalController.EditNameText", hash: 0x7555457d2eaef989) }
        static var previewModalControllerEditNameTitle: String { Localization.translate(key: "StickerPack.PreviewModalController.EditNameTitle", hash: 0xfb9a048e06db7e40) }
        static var previewModalControllerEditStickers: String { Localization.translate(key: "StickerPack.PreviewModalController.EditStickers", hash: 0x07f59d01dcc56891) }
        static var previewModalControllerRemoveForMe: String { Localization.translate(key: "StickerPack.PreviewModalController.RemoveForMe", hash: 0x8cdb41fe7696db0d) }
        static var previewModalControllerReorder: String { Localization.translate(key: "StickerPack.PreviewModalController.Reorder", hash: 0x617332210376e7c3) }
        static var previewModalControllerReplaceSticker: String { Localization.translate(key: "StickerPack.PreviewModalController.ReplaceSticker", hash: 0x3e0775250caa9880) }
        static func previewModalControllerStickerAdded(_ p1: String) -> String { Localization.translate(key: "StickerPack.PreviewModalController.StickerAdded", hash: 0x1fcaf9bee2f1450d, [p1]) }
        static var previewModalControllerStickerUpdated: String { Localization.translate(key: "StickerPack.PreviewModalController.StickerUpdated", hash: 0xe60a53dee2c6acc1) }
        static var previewModalControllerStickersBotHint: String { Localization.translate(key: "StickerPack.PreviewModalController.StickersBotHint", hash: 0xb18e8912cb294433) }
        static func setsAdd1(_ p1: Int) -> String { Localization.translate(key: "StickerPack.Sets.Add1_other", pluralHashes: .init(zeroHolder: 0xfc6f20e4d903da62, zero: 0x9393e5bfdfbc58a9, one: 0xc75db116048b785d, two: 0xc6957cf3bbfaab18, few: 0xf665dbe0e3f8a140, many: 0xcffdf86cb56ef4d4, other: 0x9bb9b4df58d746b7), [p1]) }
        static var stickers: String { Localization.translate(key: "StickerPack.Stickers", hash: 0x0391879bea130d2a) }
    }

    enum stickerSet {
        static var dontExist: String { Localization.translate(key: "StickerSet.DontExist", hash: 0x036d974e17e669ab) }
    }

    enum stickers {
        static var confirmClearRecentHeader: String { Localization.translate(key: "Stickers.Confirm.ClearRecentHeader", hash: 0xce7c161868af320c) }
        static var confirmClearRecentOK: String { Localization.translate(key: "Stickers.Confirm.ClearRecentOK", hash: 0x37ffd017b61977b7) }
        static var confirmClearRecentText: String { Localization.translate(key: "Stickers.Confirm.ClearRecentText", hash: 0x30b813f5af8b1ac1) }
        static func count(_ p1: Int) -> String { Localization.translate(key: "Stickers.Count_other", pluralHashes: .init(zeroHolder: 0x5b77436b1a7e44ea, zero: 0x9a086fa24d04d160, one: 0xba57cbbb89f7455e, two: 0xe4b3cc4bde1c0b0f, few: 0x6aa1bfcd85f7391c, many: 0x0a80703d66a3d2e1, other: 0x31025b6748ac531e), [p1]) }
        static var favorite: String { Localization.translate(key: "Stickers.Favorite", hash: 0x79bac1a4804b090c) }
        static var groupStickers: String { Localization.translate(key: "Stickers.GroupStickers", hash: 0xe9864b094b8d6240) }
        static var premium: String { Localization.translate(key: "Stickers.Premium", hash: 0xb92e736e6d399ceb) }
        static var premiumUnlock: String { Localization.translate(key: "Stickers.Premium.Unlock", hash: 0x841ecc9b5339a927) }
        static var previewPremium: String { Localization.translate(key: "Stickers.Preview.Premium", hash: 0x3b8faec2e5458acd) }
        static var recent: String { Localization.translate(key: "Stickers.Recent", hash: 0x50e7c0dddd8ce8a8) }
        static var searchAdd: String { Localization.translate(key: "Stickers.SearchAdd", hash: 0xe616e8ab7b4f5c64) }
        static var searchAdded: String { Localization.translate(key: "Stickers.SearchAdded", hash: 0xa420e8dfc1ccd73d) }
        static var trending: String { Localization.translate(key: "Stickers.Trending", hash: 0x3c55689ab337a4e0) }
        static var viewControllerCreateSticker: String { Localization.translate(key: "Stickers.ViewController.CreateSticker", hash: 0xa8c995cc0e6c759d) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonClear: String { Localization.translate(key: "VoiceOver.Common.Clear", hash: 0xfc9107667331cd1c) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonGIFs: String { Localization.translate(key: "VoiceOver.Common.GIFs", hash: 0xa38dd98f9edf2fc7) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonSticker: String { Localization.translate(key: "VoiceOver.Common.Sticker", hash: 0x061db21fe4377450) }
        static var entertainmentTabs: String { Localization.translate(key: "VoiceOver.Entertainment.Tabs", hash: 0xb64f404129ddadbf) }
        static var stickers: String { Localization.translate(key: "VoiceOver.Stickers", hash: 0xf12728c65bdfc639) }
    }
}
