import Foundation
import Localization

enum L {
    enum boost {
        static func badgeLevel(_ p1: Int) -> String { Localization.translate(key: "Boost.Badge.Level", hash: 0x687525b6bba71a83, [p1]) }
    }

    enum checkout {
        static var errorInvoiceAlreadyPaid: String { Localization.translate(key: "Checkout.ErrorInvoiceAlreadyPaid", hash: 0xc58701b7c88a091c) }
        static var errorPaymentFailed: String { Localization.translate(key: "Checkout.ErrorPaymentFailed", hash: 0x50a4238577427f0f) }
        static var errorPrecheckoutFailed: String { Localization.translate(key: "Checkout.ErrorPrecheckoutFailed", hash: 0xcc78bec02ca2b541) }
    }

    enum gift {
        static var optionsGiftBuyLimitReached: String { Localization.translate(key: "Gift.Options.Gift.BuyLimitReached", hash: 0xad821925a9ad8fe7) }
        static var sendDisallowError: String { Localization.translate(key: "Gift.Send.Disallow.Error", hash: 0x79a21fcec4a0ad55) }
        static var soldOutError: String { Localization.translate(key: "Gift.SoldOut.Error", hash: 0x8fbba32b7282abd3) }
    }

    enum modal {
        static var apply: String { Localization.translate(key: "Modal.Apply", hash: 0x4199643410e9b0cb) }
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum peer {
        static func statusMember(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Member_other", pluralHashes: .init(zeroHolder: 0x4e0c89800fd4169b, zero: 0x6eb098fbe0a7be4a, one: 0x7486ce378d6dc15c, two: 0x388c5d3ea2598cfc, few: 0xfca0c9f78d108f47, many: 0x58dcfb977a561624, other: 0x5f16edc4826ee504), [p1]) }
        static var statusRecently: String { Localization.translate(key: "Peer.Status.recently", hash: 0x99e4acbdcaf99bdc) }
        static func statusSubscribers(_ p1: Int) -> String { Localization.translate(key: "Peer.Status.Subscribers_other", pluralHashes: .init(zeroHolder: 0x51ffd89af6903239, zero: 0x34b0744ba286f3b8, one: 0xdcd3e4d5bfc80ef9, two: 0x8cd04b2ea8e06ca4, few: 0xf1b07391d470a8a6, many: 0xea3a47c88d6708be, other: 0xc6b95ad054d0551f), [p1]) }
    }

    enum selectColor {
        static var apply: String { Localization.translate(key: "SelectColor.Apply", hash: 0x7c29c2e936fbcf4e) }
        static var channelWallpaper: String { Localization.translate(key: "SelectColor.ChannelWallpaper", hash: 0x69d4236af2012b48) }
        static var channelWallpaperInfo: String { Localization.translate(key: "SelectColor.ChannelWallpaper.Info", hash: 0x6b14f97526efec8b) }
        static var emojiPackGroup: String { Localization.translate(key: "SelectColor.EmojiPack.Group", hash: 0x90e6b33b4d20a54a) }
        static var emojiPackInfoGroup: String { Localization.translate(key: "SelectColor.EmojiPack.Info.Group", hash: 0x9a32788f158afd3e) }
        static var empty: String { Localization.translate(key: "SelectColor.Empty", hash: 0xc212213e44294f7a) }
        static var groupBlockInfo: String { Localization.translate(key: "SelectColor.Group.BlockInfo", hash: 0xf688f8653d0ee6eb) }
        static var groupWallpaper: String { Localization.translate(key: "SelectColor.GroupWallpaper", hash: 0x6cc409353f38301c) }
        static var groupWallpaperInfo: String { Localization.translate(key: "SelectColor.GroupWallpaper.Info", hash: 0xd2f3f88c69e888b9) }
        static var iconInfoChannel: String { Localization.translate(key: "SelectColor.Icon.Info.Channel", hash: 0x9600cd72a6391fbb) }
        static var iconInfoChannelProfile: String { Localization.translate(key: "SelectColor.Icon.Info.Channel.Profile", hash: 0x9d03710c234b6dc3) }
        static var iconInfoGroupProfile: String { Localization.translate(key: "SelectColor.Icon.Info.Group.Profile", hash: 0xc63cea882d089d5c) }
        static var iconInfoUser: String { Localization.translate(key: "SelectColor.Icon.Info.User", hash: 0x724212a8fbf384ed) }
        static var iconInfoUserProfile: String { Localization.translate(key: "SelectColor.Icon.Info.User.Profile", hash: 0x58766041216e8399) }
        static var iconSelectOff: String { Localization.translate(key: "SelectColor.Icon.Select.Off", hash: 0x625883986f019673) }
        static var iconSelectProfile: String { Localization.translate(key: "SelectColor.Icon.Select.Profile", hash: 0x82b4e74eade8a393) }
        static var iconSelectReplies: String { Localization.translate(key: "SelectColor.Icon.Select.Replies", hash: 0xaec7c8cc41adaf9a) }
        static var message1: String { Localization.translate(key: "SelectColor.Message1", hash: 0x4c9cff7db921dd97) }
        static var message2: String { Localization.translate(key: "SelectColor.Message2", hash: 0x97d15a9d00585800) }
        static var message2PreviewText: String { Localization.translate(key: "SelectColor.Message2.Preview.Text", hash: 0x609d2f2c6a25d037) }
        static var message2PreviewTitle: String { Localization.translate(key: "SelectColor.Message2.Preview.Title", hash: 0xe56d5fd60b3e367a) }
        static var myGifts: String { Localization.translate(key: "SelectColor.MyGifts", hash: 0x7843ce9b5b5f8e74) }
        static var noGifts: String { Localization.translate(key: "SelectColor.NoGifts", hash: 0x9493d8d0f2beec91) }
        static var noGiftsName: String { Localization.translate(key: "SelectColor.NoGifts.Name", hash: 0x5db5bfaee2c22a76) }
        static var noGiftsProfile: String { Localization.translate(key: "SelectColor.NoGifts.Profile", hash: 0x4f3e2b9a3a2b1aca) }
        static var premium: String { Localization.translate(key: "SelectColor.Premium", hash: 0x9ffe2a3cc20f66e5) }
        static var profilePageTitle: String { Localization.translate(key: "SelectColor.ProfilePage.Title", hash: 0x6a2f8f89ff9f5687) }
        static var resetColorName: String { Localization.translate(key: "SelectColor.ResetColor.Name", hash: 0x5b9d2553b729d487) }
        static var resetColorProfile: String { Localization.translate(key: "SelectColor.ResetColor.Profile", hash: 0x04e63eabe9619432) }
        static var successAppearanceChannel: String { Localization.translate(key: "SelectColor.Success.Appearance.Channel", hash: 0xd2486b6150cf4479) }
        static var successAppearanceGroup: String { Localization.translate(key: "SelectColor.Success.Appearance.Group", hash: 0x99bfc54be530791d) }
        static var successAppearanceUser: String { Localization.translate(key: "SelectColor.Success.Appearance.User", hash: 0x26cdb89e9d9dcce0) }
        static var useGiftInfo: String { Localization.translate(key: "SelectColor.UseGift.Info", hash: 0x1670aecc09c2b359) }
        static var useGiftTitle: String { Localization.translate(key: "SelectColor.UseGift.Title", hash: 0x7f48c57af552cfbe) }
    }

    enum star {
        static func nftBuyFor(_ p1: String) -> String { Localization.translate(key: "Star.Nft.BuyFor", hash: 0xa4f32655f9f78501, [p1]) }
        static func nftGiftBuyConfirm(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm", hash: 0xdea68e70b460890d, [p1, p2, p3]) }
        static func nftGiftBuyConfirmSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Confirm.Self", hash: 0x17bc985d321c3057, [p1, p2]) }
        static func nftGiftBuySuccess(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success", hash: 0x77ada23bbb7e397a, [p1, p2, p3]) }
        static func nftGiftBuySuccessSelf(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Star.Nft.Gift.Buy.Success.Self", hash: 0x1b71b4a840705f1e, [p1, p2]) }
        static func nftGiftConfirmOk(_ p1: String) -> String { Localization.translate(key: "Star.Nft.Gift.Confirm.Ok", hash: 0x11bc066f1ffd2ae1, [p1]) }
        static var nftGiftConfirmTitle: String { Localization.translate(key: "Star.Nft.Gift.Confirm.Title", hash: 0x140cfc995865c12e) }
    }

    enum telegram {
        static var appearanceViewController: String { Localization.translate(key: "Telegram.AppearanceViewController", hash: 0x573c298b4a22d36d) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static func colorAnd(_ p1: String, _ p2: String) -> String { Localization.translate(key: "VoiceOver.Color.And", hash: 0x920800b0964c7772, [p1, p2]) }
        static var colorThreeTone: String { Localization.translate(key: "VoiceOver.Color.ThreeTone", hash: 0xef115b1bb2b14b69) }
        static var colorTwoTone: String { Localization.translate(key: "VoiceOver.Color.TwoTone", hash: 0xeba18779086ddbde) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonFilter: String { Localization.translate(key: "VoiceOver.Common.Filter", hash: 0xeddc373a1c42e2ed) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
    }
}
