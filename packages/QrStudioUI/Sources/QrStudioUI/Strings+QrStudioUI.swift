import Foundation
import Localization

enum L {
    enum qrStudio {
        static var colorsTabViewTitle: String { Localization.translate(key: "QrStudio.ColorsTabView.Title", hash: 0xa79380567a5a48b2) }
        static var controllerCodeExpiresInMinute: String { Localization.translate(key: "QrStudio.Controller.CodeExpiresInMinute", hash: 0xed6ddd372b80afc1) }
        static var controllerCodeFree: String { Localization.translate(key: "QrStudio.Controller.CodeFree", hash: 0xd9cbe30c4224d9b6) }
        static var controllerCodePermanent: String { Localization.translate(key: "QrStudio.Controller.CodePermanent", hash: 0x153e6bb2b8381f2a) }
        static var controllerCodeReset: String { Localization.translate(key: "QrStudio.Controller.CodeReset", hash: 0x2d22ddeea9e02d6c) }
        static var controllerCopyImage: String { Localization.translate(key: "QrStudio.Controller.CopyImage", hash: 0x3cf6d410a0c671b3) }
        static var controllerFeeRestored: String { Localization.translate(key: "QrStudio.Controller.FeeRestored", hash: 0x29b3aedb5c0d160e) }
        static var controllerImageCopied: String { Localization.translate(key: "QrStudio.Controller.ImageCopied", hash: 0x91e4de00f0d4d79c) }
        static var controllerLinkCopied: String { Localization.translate(key: "QrStudio.Controller.LinkCopied", hash: 0xd80fccc9d5171567) }
        static var controllerMenuCopyLink: String { Localization.translate(key: "QrStudio.Controller.MenuCopyLink", hash: 0xbfa2f7dc1b0b6cb2) }
        static var controllerMenuDisableTimer: String { Localization.translate(key: "QrStudio.Controller.MenuDisableTimer", hash: 0xf293fed01f5c9698) }
        static var controllerMenuExpireAfterMinute: String { Localization.translate(key: "QrStudio.Controller.MenuExpireAfterMinute", hash: 0x8cd7c05e4dd3caa6) }
        static var controllerMenuResetCode: String { Localization.translate(key: "QrStudio.Controller.MenuResetCode", hash: 0x40745689e3d5ccd3) }
        static var controllerMenuRestoreFee: String { Localization.translate(key: "QrStudio.Controller.MenuRestoreFee", hash: 0xb28e46a0c02a6e5e) }
        static var controllerMenuSaveImage: String { Localization.translate(key: "QrStudio.Controller.MenuSaveImage", hash: 0xf24612fbf8583f0e) }
        static var controllerMenuShare: String { Localization.translate(key: "QrStudio.Controller.MenuShare", hash: 0x35c33f65f304e890) }
        static func controllerPillExpiresIn(_ p1: String) -> String { Localization.translate(key: "QrStudio.Controller.PillExpiresIn", hash: 0x73e9800b12f40cc3, [p1]) }
        static var controllerPillFree: String { Localization.translate(key: "QrStudio.Controller.PillFree", hash: 0x532a210b3bab066d) }
        static var controllerPillPermanent: String { Localization.translate(key: "QrStudio.Controller.PillPermanent", hash: 0x14abaa90fc7b6f2e) }
        static func controllerPillRemoveFee(_ p1: String) -> String { Localization.translate(key: "QrStudio.Controller.PillRemoveFee", hash: 0xf2328130979305b3, [p1]) }
        static var controllerPremiumEmoji: String { Localization.translate(key: "QrStudio.Controller.PremiumEmoji", hash: 0x192b9ce4cfa36582) }
        static var controllerSomethingWentWrong: String { Localization.translate(key: "QrStudio.Controller.SomethingWentWrong", hash: 0x34e63eabf9aa6de4) }
        static var controllerSubscribe: String { Localization.translate(key: "QrStudio.Controller.Subscribe", hash: 0x0a336ec84b5eb640) }
        static var giftsTabViewBrowse: String { Localization.translate(key: "QrStudio.GiftsTabView.Browse", hash: 0x548be5e36e67f764) }
        static var giftsTabViewEmptyText: String { Localization.translate(key: "QrStudio.GiftsTabView.EmptyText", hash: 0x820a67fe7dfae7b6) }
        static var giftsTabViewEmptyTitle: String { Localization.translate(key: "QrStudio.GiftsTabView.EmptyTitle", hash: 0xe66b5da3d12ebca3) }
        static var giftsTabViewTitle: String { Localization.translate(key: "QrStudio.GiftsTabView.Title", hash: 0xbc33680b115453f4) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonGift: String { Localization.translate(key: "VoiceOver.Common.Gift", hash: 0x24df779dbcbe762a) }
        static var commonQRCode: String { Localization.translate(key: "VoiceOver.Common.QRCode", hash: 0x5414db2d26ba252c) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
    }
}
