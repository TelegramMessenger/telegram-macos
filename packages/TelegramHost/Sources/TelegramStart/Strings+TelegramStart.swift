import Foundation
import Localization

enum L {
    enum desktopTray {
        static var closeTelegram: String { Localization.translate(key: "DesktopTray.CloseTelegram", hash: 0x0c2249bc0081cac9) }
        static var disableNotifications: String { Localization.translate(key: "DesktopTray.DisableNotifications", hash: 0xf926d0c1b144a647) }
        static var enableNotifications: String { Localization.translate(key: "DesktopTray.EnableNotifications", hash: 0x9416b88e0bbd3156) }
        static var openTelegram: String { Localization.translate(key: "DesktopTray.OpenTelegram", hash: 0xc0dd8dc93c50a107) }
    }

    enum loginWidget {
        static var logIn: String { Localization.translate(key: "LoginWidget.LogIn", hash: 0x089fbc7c026061b0) }
    }

    enum passkeys {
        static func securityKeyChooseAccount(_ p1: String) -> String { Localization.translate(key: "Passkeys.SecurityKey.ChooseAccount", hash: 0x5e9d1264785da299, [p1]) }
        static func securityKeyEnterPin(_ p1: String) -> String { Localization.translate(key: "Passkeys.SecurityKey.EnterPin", hash: 0xe82bc1ed0ab6cd0d, [p1]) }
        static var securityKeyFailed: String { Localization.translate(key: "Passkeys.SecurityKey.Failed", hash: 0x9b7607be3d87a9c8) }
        static var securityKeyInsert: String { Localization.translate(key: "Passkeys.SecurityKey.Insert", hash: 0x2eb3611fd26c2558) }
        static var securityKeyKeyFull: String { Localization.translate(key: "Passkeys.SecurityKey.KeyFull", hash: 0x24a175758a91e3c4) }
        static var securityKeyNoAccess: String { Localization.translate(key: "Passkeys.SecurityKey.NoAccess", hash: 0x6e38af8b5d2f86e4) }
        static func securityKeyNoPasskey(_ p1: String) -> String { Localization.translate(key: "Passkeys.SecurityKey.NoPasskey", hash: 0xd1984766bc73fba3, [p1]) }
        static var securityKeyNoPinProgram: String { Localization.translate(key: "Passkeys.SecurityKey.NoPinProgram", hash: 0xbfb432e0b333f437) }
        static var securityKeyOtherAccount: String { Localization.translate(key: "Passkeys.SecurityKey.OtherAccount", hash: 0x4ba4fd76b7ee4448) }
        static var securityKeyPinBlocked: String { Localization.translate(key: "Passkeys.SecurityKey.PinBlocked", hash: 0x5f54bd71f917a5bf) }
        static var securityKeyPinExpired: String { Localization.translate(key: "Passkeys.SecurityKey.PinExpired", hash: 0x3d30b9aaaff2c92e) }
        static var securityKeyPinLabel: String { Localization.translate(key: "Passkeys.SecurityKey.PinLabel", hash: 0x8094b2111e004b37) }
        static var securityKeyPinMissing: String { Localization.translate(key: "Passkeys.SecurityKey.PinMissing", hash: 0x7d84ec88b77e3866) }
        static var securityKeyPinPaused: String { Localization.translate(key: "Passkeys.SecurityKey.PinPaused", hash: 0x2e1af865b3c1e547) }
        static var securityKeyScanFinger: String { Localization.translate(key: "Passkeys.SecurityKey.ScanFinger", hash: 0xd1537a53a00793d9) }
        static var securityKeyTimedOut: String { Localization.translate(key: "Passkeys.SecurityKey.TimedOut", hash: 0x96f8c42f6b2f1715) }
        static var securityKeyTouch: String { Localization.translate(key: "Passkeys.SecurityKey.Touch", hash: 0xb33e4060ea2cb9a3) }
        static var securityKeyTouchChosen: String { Localization.translate(key: "Passkeys.SecurityKey.TouchChosen", hash: 0xe5e2138464845f53) }
        static func securityKeyUnusualPin(_ p1: Int) -> String { Localization.translate(key: "Passkeys.SecurityKey.UnusualPin", hash: 0xa8f691660194edad, [p1]) }
        static var securityKeyWrongFinger: String { Localization.translate(key: "Passkeys.SecurityKey.WrongFinger", hash: 0xe4b8447e537db696) }
        static func securityKeyWrongPin(_ p1: Int) -> String { Localization.translate(key: "Passkeys.SecurityKey.WrongPin", hash: 0x943f96bf79e6deb7, [p1]) }
    }

    enum privacySettings {
        static var passkey: String { Localization.translate(key: "PrivacySettings.Passkey", hash: 0x912c19d42b5ae7bd) }
    }
}
