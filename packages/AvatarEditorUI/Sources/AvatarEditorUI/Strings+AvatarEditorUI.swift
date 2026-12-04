import Foundation
import Localization

enum L {
    enum avatar {
        static var backgroundPatters: String { Localization.translate(key: "Avatar.Background.Patters", hash: 0x6f9a4bdbdbe6d6f3) }
        static var backgroundPlainGradient: String { Localization.translate(key: "Avatar.Background.PlainGradient", hash: 0xad71695267b3eb8d) }
        static var preview: String { Localization.translate(key: "Avatar.Preview", hash: 0x8959a12e8ea7b3c5) }
    }

    enum customAvatar {
        static var enterSymbol: String { Localization.translate(key: "CustomAvatar.EnterSymbol", hash: 0x67a6568489a928ef) }
        static var enterSymbolInfo: String { Localization.translate(key: "CustomAvatar.EnterSymbol.Info", hash: 0x555dedfc6a5873f6) }
        static var titleBackground: String { Localization.translate(key: "CustomAvatar.Title.Background", hash: 0xf63c432ac0621115) }
    }

    enum editImage {
        static var controlsCutOutObject: String { Localization.translate(key: "EditImage.Controls.CutOutObject", hash: 0x979faee962b800cf) }
        static var modalControllerEditsChanged: String { Localization.translate(key: "EditImage.ModalController.EditsChanged", hash: 0x413e7cc3e829c21e) }
        static var modalControllerSaveFailed: String { Localization.translate(key: "EditImage.ModalController.SaveFailed", hash: 0x0b5bbd88f5ac2c83) }
    }

    enum editImageControl {
        static var reset: String { Localization.translate(key: "EditImageControl.Reset", hash: 0x161eacadfff1c112) }
    }

    enum modal {
        static var `set`: String { Localization.translate(key: "Modal.Set", hash: 0xc5fb3547f5f2a890) }
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum selectAreaControl {
        static var dimensionOriginal: String { Localization.translate(key: "SelectAreaControl.Dimension.Original", hash: 0x3274f17b5aa7bb4f) }
        static var dimensionSquare: String { Localization.translate(key: "SelectAreaControl.Dimension.Square", hash: 0x5450a095f9622d55) }
    }

    enum stickers {
        static var premiumUnlock: String { Localization.translate(key: "Stickers.Premium.Unlock", hash: 0x841ecc9b5339a927) }
        static var previewPremium: String { Localization.translate(key: "Stickers.Preview.Premium", hash: 0x3b8faec2e5458acd) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum videoAvatar {
        static var buttonCancel: String { Localization.translate(key: "VideoAvatar.Button.Cancel", hash: 0x45fed79e7a8a5f7b) }
        static var buttonSet: String { Localization.translate(key: "VideoAvatar.Button.Set", hash: 0x0f74fb96167055e6) }
    }

    enum voiceOver {
        static var commonAspectRatio: String { Localization.translate(key: "VoiceOver.Common.AspectRatio", hash: 0xeabd043366e0cc0e) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonColor: String { Localization.translate(key: "VoiceOver.Common.Color", hash: 0xd6d69341e4f94660) }
        static var commonCrop: String { Localization.translate(key: "VoiceOver.Common.Crop", hash: 0xa082b611cf9e57e6) }
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonDraw: String { Localization.translate(key: "VoiceOver.Common.Draw", hash: 0x829ad2e280acd248) }
        static var commonEdit: String { Localization.translate(key: "VoiceOver.Common.Edit", hash: 0xad7e1f22bfa8834f) }
        static var commonFlip: String { Localization.translate(key: "VoiceOver.Common.Flip", hash: 0x910d5f631a7b5cb8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonReset: String { Localization.translate(key: "VoiceOver.Common.Reset", hash: 0xdcb6dec5c7911065) }
        static var commonResize: String { Localization.translate(key: "VoiceOver.Common.Resize", hash: 0xfd570723aa24ae6c) }
        static var commonRotate: String { Localization.translate(key: "VoiceOver.Common.Rotate", hash: 0x61ed6393be78f496) }
        static var commonSelected: String { Localization.translate(key: "VoiceOver.Common.Selected", hash: 0x593525eccec2ef52) }
        static var commonWallpaper: String { Localization.translate(key: "VoiceOver.Common.Wallpaper", hash: 0xb94efac88f845b81) }
        static var commonZoom: String { Localization.translate(key: "VoiceOver.Common.Zoom", hash: 0x9c2e41a75509146b) }
        static var mediaTrimmedRange: String { Localization.translate(key: "VoiceOver.Media.TrimmedRange", hash: 0xf4f9de5ed6e049fd) }
        static var segmentAvatarOptions: String { Localization.translate(key: "VoiceOver.Segment.AvatarOptions", hash: 0x75a73b8bd07fb50e) }
    }
}
