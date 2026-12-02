import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
    }

    enum appDelegate {
        static var quit: String { Localization.translate(key: "AppDelegate.Quit", hash: 0xfe794b92c48fe92f) }
    }

    enum coldStart {
        static var passlockControllerDiskUnavailable: String { Localization.translate(key: "ColdStart.PasslockController.DiskUnavailable", hash: 0x55fa55d99f29ee39) }
        static var passlockControllerEncryptionKeyDamaged: String { Localization.translate(key: "ColdStart.PasslockController.EncryptionKeyDamaged", hash: 0x50b510d42be6d3db) }
        static var passlockControllerEraseConfirmation: String { Localization.translate(key: "ColdStart.PasslockController.EraseConfirmation", hash: 0x679c2b080783bb91) }
        static var passlockControllerEraseFailed: String { Localization.translate(key: "ColdStart.PasslockController.EraseFailed", hash: 0xa54363c3d294a09c) }
        static var passlockControllerKeyDamaged: String { Localization.translate(key: "ColdStart.PasslockController.KeyDamaged", hash: 0x4cf9d669bdb29769) }
        static var passlockControllerKeyMismatch: String { Localization.translate(key: "ColdStart.PasslockController.KeyMismatch", hash: 0xe346cb2035526959) }
        static var passlockControllerKeyMissing: String { Localization.translate(key: "ColdStart.PasslockController.KeyMissing", hash: 0x400c7aae85422334) }
        static var passlockControllerKeyUnavailable: String { Localization.translate(key: "ColdStart.PasslockController.KeyUnavailable", hash: 0xdebd29019f9cffc0) }
        static var passlockControllerLogOutAndErase: String { Localization.translate(key: "ColdStart.PasslockController.LogOutAndErase", hash: 0xe04834982464a42c) }
        static var passlockControllerTryAgain: String { Localization.translate(key: "ColdStart.PasslockController.TryAgain", hash: 0x14425d001ab381e4) }
        static var recoveryNotReady: String { Localization.translate(key: "ColdStart.Recovery.NotReady", hash: 0xd73df110d32faaca) }
        static var recoveryOpening: String { Localization.translate(key: "ColdStart.Recovery.Opening", hash: 0x4ddd1ebe6e08d6f7) }
        static var recoveryReset: String { Localization.translate(key: "ColdStart.Recovery.Reset", hash: 0xfedfcac1f0394857) }
        static var recoveryResetConfirmation: String { Localization.translate(key: "ColdStart.Recovery.ResetConfirmation", hash: 0x381b1363e0f3e530) }
        static var recoveryResetNoPasscode: String { Localization.translate(key: "ColdStart.Recovery.ResetNoPasscode", hash: 0xc101cc39dbc64e06) }
    }

    enum deviceKeyRecovery {
        static var automaticContinuation: String { Localization.translate(key: "DeviceKeyRecovery.AutomaticContinuation", hash: 0xf6fffaf767660f2b) }
        static var waiting: String { Localization.translate(key: "DeviceKeyRecovery.Waiting", hash: 0x8dab6e634c6e6125) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
    }

    enum opmize {
        static var databaseViewKeepOpen: String { Localization.translate(key: "Opmize.DatabaseView.KeepOpen", hash: 0x7eb074c7dca21268) }
    }

    enum passcode {
        static var autoLockDisabled: String { Localization.translate(key: "Passcode.AutoLock.Disabled", hash: 0xff85b9c51b254443) }
        static func autoLockIfAway(_ p1: String) -> String { Localization.translate(key: "Passcode.AutoLock.IfAway", hash: 0xd604ac94fca2054c, [p1]) }
        static var autolock: String { Localization.translate(key: "Passcode.Autolock", hash: 0xe5346e4a0a9d0ce9) }
        static var change: String { Localization.translate(key: "Passcode.Change", hash: 0xf12255d79a6c7cfa) }
        static var controllersRecoveryRequired: String { Localization.translate(key: "Passcode.Controllers.RecoveryRequired", hash: 0x6b4c32e623ebc092) }
        static var controllersWalletDifferentPasscode: String { Localization.translate(key: "Passcode.Controllers.WalletDifferentPasscode", hash: 0x0ef0abd11867af92) }
        static var controllersWalletEarlierPasscode: String { Localization.translate(key: "Passcode.Controllers.WalletEarlierPasscode", hash: 0x48577d9828da6446) }
        static var controllersWalletResetAcknowledgement: String { Localization.translate(key: "Passcode.Controllers.WalletResetAcknowledgement", hash: 0x503ca7e060a4c02e) }
        static var controllersWalletResetConfirm: String { Localization.translate(key: "Passcode.Controllers.WalletResetConfirm", hash: 0x65c7f0f2a941f191) }
        static var controllersWalletResetConsequence: String { Localization.translate(key: "Passcode.Controllers.WalletResetConsequence", hash: 0x3c42875100538c78) }
        static var controllersWalletResetHeader: String { Localization.translate(key: "Passcode.Controllers.WalletResetHeader", hash: 0x69b75d9186546a16) }
        static var enterPasscodePlaceholder: String { Localization.translate(key: "Passcode.EnterPasscodePlaceholder", hash: 0xcd5a43490eba4231) }
        static var lockControllerCheckingPasscode: String { Localization.translate(key: "Passcode.LockController.CheckingPasscode", hash: 0xbdfb489f7c1a3658) }
        static var lockControllerEncryptionKeyDamaged: String { Localization.translate(key: "Passcode.LockController.EncryptionKeyDamaged", hash: 0x6a57c562fc7c255c) }
        static var lockControllerEraseConfirmation: String { Localization.translate(key: "Passcode.LockController.EraseConfirmation", hash: 0xa12136e016ea7d29) }
        static var lockControllerEraseFailed: String { Localization.translate(key: "Passcode.LockController.EraseFailed", hash: 0xe083bd6b2b4054d0) }
        static var lockControllerKeyDamaged: String { Localization.translate(key: "Passcode.LockController.KeyDamaged", hash: 0x791f80526a43a3d8) }
        static var lockControllerKeyMismatch: String { Localization.translate(key: "Passcode.LockController.KeyMismatch", hash: 0x989b343fad64d01f) }
        static var lockControllerKeyMissing: String { Localization.translate(key: "Passcode.LockController.KeyMissing", hash: 0xe388e1c838099156) }
        static var lockControllerLogOutAndErase: String { Localization.translate(key: "Passcode.LockController.LogOutAndErase", hash: 0x7e3c56813c722428) }
        static var lockControllerTryAgain: String { Localization.translate(key: "Passcode.LockController.TryAgain", hash: 0xdecd22c8cd41a5fb) }
        static var lostDescription: String { Localization.translate(key: "Passcode.Lost.Description", hash: 0x8aa2061baf24eb88) }
        static var or: String { Localization.translate(key: "Passcode.Or", hash: 0x16e80ffb22210cd0) }
        static var settingsViewControllerConfirmWithPasscode: String { Localization.translate(key: "Passcode.SettingsViewController.ConfirmWithPasscode", hash: 0xad74dd2c808cbd9f) }
        static var settingsViewControllerConfirmWithTouchId: String { Localization.translate(key: "Passcode.SettingsViewController.ConfirmWithTouchId", hash: 0xa16b610af8f5f4d9) }
        static var settingsViewControllerLockTelegram: String { Localization.translate(key: "Passcode.SettingsViewController.LockTelegram", hash: 0xf1d8eb6f80da271b) }
        static var settingsViewControllerLockWallet: String { Localization.translate(key: "Passcode.SettingsViewController.LockWallet", hash: 0x1baaf673bbe97741) }
        static var settingsViewControllerWalletInfo: String { Localization.translate(key: "Passcode.SettingsViewController.WalletInfo", hash: 0x6944e2ae69aa5f5a) }
        static var strengthEstimateNormal: String { Localization.translate(key: "Passcode.StrengthEstimate.Normal", hash: 0x868dfe9c49fad2c6) }
        static var strengthEstimateStrong: String { Localization.translate(key: "Passcode.StrengthEstimate.Strong", hash: 0x485bc307a0ee1769) }
        static var strengthEstimateWeak: String { Localization.translate(key: "Passcode.StrengthEstimate.Weak", hash: 0x96f64b6cea21496a) }
        static var strengthTitle: String { Localization.translate(key: "Passcode.Strength.Title", hash: 0x307c69274b23d5d0) }
        static var turnOff: String { Localization.translate(key: "Passcode.TurnOff", hash: 0xb310c22145fdee5f) }
        static var turnOn: String { Localization.translate(key: "Passcode.TurnOn", hash: 0x16e7ad554b9b9c8e) }
        static var unlockTouchIdReason: String { Localization.translate(key: "Passcode.UnlockTouchIdReason", hash: 0x521cfa58cb0b82d9) }
        static var useTouchId: String { Localization.translate(key: "Passcode.UseTouchId", hash: 0xf531d055587c737a) }
    }

    enum passcodeController {
        static func cooldown(_ p1: Int) -> String { Localization.translate(key: "PasscodeController.Cooldown_other", pluralHashes: .init(zeroHolder: 0x28828805e7689474, zero: 0xd5fe2d8222a681e0, one: 0xd7d39479f9880341, two: 0x404869ca72b81ab0, few: 0xfbcc374d330ca03f, many: 0x157c8e50b57cd53a, other: 0xdecf75270168d160), [p1]) }
        static var currentPlaceholder: String { Localization.translate(key: "PasscodeController.Current.Placeholder", hash: 0x8464e83b3121e9cf) }
        static var enterPasscodePlaceholder: String { Localization.translate(key: "PasscodeController.EnterPasscode.Placeholder", hash: 0xc6a3802bc99ae09e) }
        static var errorCurrent: String { Localization.translate(key: "PasscodeController.Error.Current", hash: 0x2a5a223930dc35ee) }
        static var errorDifferent: String { Localization.translate(key: "PasscodeController.Error.Different", hash: 0x5528ccad4d129419) }
        static var headerCurrent: String { Localization.translate(key: "PasscodeController.Header.Current", hash: 0x74e232644ed6abc4) }
        static var headerNew: String { Localization.translate(key: "PasscodeController.Header.New", hash: 0x3cd5614eb72494b0) }
        static var installTitle: String { Localization.translate(key: "PasscodeController.Install.Title", hash: 0x7e6f70325a29e8b3) }
        static var reEnterPasscodePlaceholder: String { Localization.translate(key: "PasscodeController.ReEnterPasscode.Placeholder", hash: 0xe039e559323472f9) }
        static var syncFailed: String { Localization.translate(key: "PasscodeController.SyncFailed", hash: 0x666bb968cde538ee) }
        static var text: String { Localization.translate(key: "PasscodeController.Text", hash: 0x9acc117a2c397ed3) }
        static var walletDisableWarning: String { Localization.translate(key: "PasscodeController.WalletDisableWarning", hash: 0x9bd21ec630d3e644) }
        static var walletProtectionFailed: String { Localization.translate(key: "PasscodeController.WalletProtectionFailed", hash: 0xda21b05a249ce47c) }
        static var walletProtectionInfo: String { Localization.translate(key: "PasscodeController.WalletProtectionInfo", hash: 0xd5c8d11a2b5c3f47) }
    }

    enum telegram {
        static var passcodeSettingsViewController: String { Localization.translate(key: "Telegram.PasscodeSettingsViewController", hash: 0xa7cac96c26d75b18) }
        static var upgradeDatabaseText: String { Localization.translate(key: "Telegram.UpgradeDatabase.Text", hash: 0x830ad171f4c2a8d7) }
        static var upgradeDatabaseTitle: String { Localization.translate(key: "Telegram.UpgradeDatabase.Title", hash: 0x3eac2012c4563b2c) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
        static func seconds(_ p1: Int) -> String { Localization.translate(key: "Timer.Seconds_other", pluralHashes: .init(zeroHolder: 0x30a1c6cb95268464, zero: 0x80898bb2b612916f, one: 0x239a88219293a14d, two: 0x87f0d1d5b33365c6, few: 0x00293052586a664d, many: 0x1ebb81dfb46b6306, other: 0x5b107c9a82eb7979), [p1]) }
    }

    enum voiceOver {
        static var commonUnlock: String { Localization.translate(key: "VoiceOver.Common.Unlock", hash: 0x5b9493ac906414ff) }
    }
}
