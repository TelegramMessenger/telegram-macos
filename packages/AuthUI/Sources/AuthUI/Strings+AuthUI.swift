import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
        static var yes: String { Localization.translate(key: "Alert.Yes", hash: 0xba3abfa11edadfbc) }
    }

    enum auth {
        static var controllerSmsFeeHeader: String { Localization.translate(key: "Auth.Controller.SmsFeeHeader", hash: 0x9156f458a2cd2b77) }
        static var controllerSmsFeeInfo: String { Localization.translate(key: "Auth.Controller.SmsFeeInfo", hash: 0x302c0adef710d742) }
        static func loginConfirmPhone(_ p1: String) -> String { Localization.translate(key: "Auth.Login.ConfirmPhone", hash: 0xe531e15b1e89d09e, [p1]) }
        static var loginWithPasskey: String { Localization.translate(key: "Auth.LoginWithPasskey", hash: 0x20c0175a6f44aa68) }
    }

    enum authEmailSetup {
        static var description: String { Localization.translate(key: "AuthEmailSetup.Description", hash: 0x171b890b8db6a541) }
        static var errorEmailNotAllowed: String { Localization.translate(key: "AuthEmailSetup.ErrorEmailNotAllowed", hash: 0x23c2b81714bc5c7f) }
        static var errorInvalidEmail: String { Localization.translate(key: "AuthEmailSetup.ErrorInvalidEmail", hash: 0x7382c45fa0acac7e) }
        static var placeholder: String { Localization.translate(key: "AuthEmailSetup.Placeholder", hash: 0x6cadc8047a63cfbb) }
        static var title: String { Localization.translate(key: "AuthEmailSetup.Title", hash: 0x4c17a062de29611c) }
    }

    enum contacts {
        static var firstNamePlaceholder: String { Localization.translate(key: "Contacts.FirstName.Placeholder", hash: 0x0d362937999afea4) }
        static var lastNamePlaceholder: String { Localization.translate(key: "Contacts.LastName.Placeholder", hash: 0x6d7ef8aceda7e2bb) }
    }

    enum login {
        static var anonymousNumbers: String { Localization.translate(key: "Login.AnonymousNumbers", hash: 0x1403585bb3917872) }
        static var codePlaceholder: String { Localization.translate(key: "Login.codePlaceholder", hash: 0x310df07b943585c8) }
        static var connectionErrorHeader: String { Localization.translate(key: "Login.ConnectionError.Header", hash: 0xadcc0053d85c44c7) }
        static var connectionErrorInfo: String { Localization.translate(key: "Login.ConnectionError.Info", hash: 0xe8015e51db16b9d1) }
        static var connectionErrorTryAgain: String { Localization.translate(key: "Login.ConnectionError.TryAgain", hash: 0x8022f5609f16c126) }
        static var connectionErrorUseProxy: String { Localization.translate(key: "Login.ConnectionError.UseProxy", hash: 0xd4f67c1cf142c4f9) }
        static var countryLabel: String { Localization.translate(key: "Login.countryLabel", hash: 0x45415ddd08adc262) }
        static func enterPhraseBeginningText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Login.EnterPhraseBeginningText", hash: 0x25e199d54942dfb3, [p1, p2]) }
        static var enterPhrasePlaceholder: String { Localization.translate(key: "Login.EnterPhrasePlaceholder", hash: 0x796aa0ec3a9e58ef) }
        static func enterPhraseText(_ p1: String) -> String { Localization.translate(key: "Login.EnterPhraseText", hash: 0x89bc984eb3c3c09a, [p1]) }
        static var enterPhraseTitle: String { Localization.translate(key: "Login.EnterPhraseTitle", hash: 0x95ac7ae42e81230e) }
        static func enterWordBeginningText(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Login.EnterWordBeginningText", hash: 0x0b7da6327bf498a9, [p1, p2]) }
        static var enterWordPlaceholder: String { Localization.translate(key: "Login.EnterWordPlaceholder", hash: 0x83a464f44604391e) }
        static func enterWordText(_ p1: String) -> String { Localization.translate(key: "Login.EnterWordText", hash: 0xca6f4784b58f449f, [p1]) }
        static var enterWordTitle: String { Localization.translate(key: "Login.EnterWordTitle", hash: 0x0cf63438af106446) }
        static var errorAppOutdated: String { Localization.translate(key: "Login.Error.AppOutdated", hash: 0x1d837b51bee489e5) }
        static var errorTimeout: String { Localization.translate(key: "Login.Error.Timeout", hash: 0x54d05e5e9582f346) }
        static var errorUndefined: String { Localization.translate(key: "Login.Error.Undefined", hash: 0x0fb732225add6dc5) }
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
        static var invalidCountryCode: String { Localization.translate(key: "Login.InvalidCountryCode", hash: 0x15d471de5809d3aa) }
        static var invalidFirstNameError: String { Localization.translate(key: "Login.InvalidFirstNameError", hash: 0xdc28867dfbb1446b) }
        static var invalidLastNameError: String { Localization.translate(key: "Login.InvalidLastNameError", hash: 0x26012c356194cb33) }
        static var newCancelConfirm: String { Localization.translate(key: "Login.New.Cancel.Confirm", hash: 0xf2de8e6d6349b6e1) }
        static func newCodeCallInfo(_ p1: String) -> String { Localization.translate(key: "Login.New.Code.CallInfo", hash: 0x41e558f9de52de62, [p1]) }
        static func newCodeCodeInfo(_ p1: String) -> String { Localization.translate(key: "Login.New.Code.CodeInfo", hash: 0x33527b299fea59cd, [p1]) }
        static func newCodeEmail(_ p1: String) -> String { Localization.translate(key: "Login.New.Code.Email", hash: 0x859955b7c3490669, [p1]) }
        static var newCodeEnterCode: String { Localization.translate(key: "Login.New.Code.EnterCode", hash: 0x6f46ae0d7aa9a465) }
        static var newCodeEnterSms: String { Localization.translate(key: "Login.New.Code.EnterSms", hash: 0x5945daebb87a0f40) }
        static func newCodeFragmentInfo(_ p1: String) -> String { Localization.translate(key: "Login.New.Code.FragmentInfo", hash: 0xfc3d3aa9e72eb411, [p1]) }
        static func newCodeSmsInfo(_ p1: String) -> String { Localization.translate(key: "Login.New.Code.SmsInfo", hash: 0x14bc3baa505ee8eb, [p1]) }
        static var newEmailAlert: String { Localization.translate(key: "Login.New.Email.Alert", hash: 0x17f87dfe75697c6a) }
        static var newEmailAlertReset: String { Localization.translate(key: "Login.New.Email.Alert.Reset", hash: 0x70422a2e03ffd44d) }
        static func newEmailFooter(_ p1: String) -> String { Localization.translate(key: "Login.New.Email.Footer", hash: 0x2127c9fef719395f, [p1]) }
        static var newEmailHeader: String { Localization.translate(key: "Login.New.Email.Header", hash: 0xf8d105f405127626) }
        static var newEmailInfo: String { Localization.translate(key: "Login.New.Email.Info", hash: 0x32731f0c282680b7) }
        static var newPasswordInfo: String { Localization.translate(key: "Login.New.Password.Info", hash: 0xc651f83dfa7559cf) }
        static var newPasswordLabel: String { Localization.translate(key: "Login.New.Password.Label", hash: 0x39518f9a5b4deaa7) }
        static var newPasswordPlaceholder: String { Localization.translate(key: "Login.New.Password.Placeholder", hash: 0xe2f13b64332dfda5) }
        static var newPhoneBannedError: String { Localization.translate(key: "Login.New.PhoneBannedError", hash: 0x873c7fbce640b5b0) }
        static var newPhoneNumber: String { Localization.translate(key: "Login.New.PhoneNumber", hash: 0xe5c8cfa5dc61c276) }
        static var newRegisterHeader: String { Localization.translate(key: "Login.New.Register.Header", hash: 0x67e28c70c0ab20ca) }
        static var newRegisterInfo: String { Localization.translate(key: "Login.New.Register.Info", hash: 0xf06868bd44df14b3) }
        static var newRegisterNext: String { Localization.translate(key: "Login.New.Register.Next", hash: 0xb5bd39d8b36a21d2) }
        static var newRegisterRemove: String { Localization.translate(key: "Login.New.Register.Remove", hash: 0xf68fea056fa8000c) }
        static var newRegisterSelect: String { Localization.translate(key: "Login.New.Register.Select", hash: 0x4c0c286b39be0548) }
        static var newResetAble: String { Localization.translate(key: "Login.New.Reset.Able", hash: 0xa2fa818a64242d15) }
        static var newResetButton: String { Localization.translate(key: "Login.New.Reset.Button", hash: 0xa22ceee8ed9263f8) }
        static var newResetHeader: String { Localization.translate(key: "Login.New.Reset.Header", hash: 0x0af2eb4fb2999666) }
        static func newResetInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Login.New.Reset.Info", hash: 0x4c928e568ef30b74, [p1, p2]) }
        static var newResetWillAble: String { Localization.translate(key: "Login.New.Reset.WillAble", hash: 0x75d8d61633a8ee37) }
        static var next: String { Localization.translate(key: "Login.Next", hash: 0x5090244fb882da8f) }
        static var nextFragment: String { Localization.translate(key: "Login.Next.Fragment", hash: 0xf2768c3d0dbf6ca7) }
        static var passwordForgot: String { Localization.translate(key: "Login.PasswordForgot", hash: 0xce9b2257839eeb7f) }
        static var phoneDialed: String { Localization.translate(key: "Login.PhoneDialed", hash: 0xbeb006a60f7e9719) }
        static var phoneFieldPlaceholder: String { Localization.translate(key: "Login.phoneFieldPlaceholder", hash: 0x95dee992cd5be2aa) }
        static var phoneNumberAlreadyAuthorized: String { Localization.translate(key: "Login.PhoneNumberAlreadyAuthorized", hash: 0xb2ddca059ca008aa) }
        static var phoneNumberAlreadyAuthorizedSwitch: String { Localization.translate(key: "Login.PhoneNumberAlreadyAuthorized.Switch", hash: 0x455891e3b61e79ed) }
        static var qr1Help1: String { Localization.translate(key: "Login.QR1.Help1", hash: 0xdb41570e021e8121) }
        static var qr1Help3: String { Localization.translate(key: "Login.QR1.Help3", hash: 0xee7ba8ea51c67ec5) }
        static var qr2Help2: String { Localization.translate(key: "Login.QR2.Help2", hash: 0x3b61eb77dbac6905) }
        static var qrCancel: String { Localization.translate(key: "Login.QR.Cancel", hash: 0x71f290fd84c1a4f6) }
        static var qrLogin: String { Localization.translate(key: "Login.QR.Login", hash: 0xcc166b8dd72c2f50) }
        static var qrTitle: String { Localization.translate(key: "Login.QR.Title", hash: 0x79e376a2a27b1fe8) }
        static var recoveryMailFailed: String { Localization.translate(key: "Login.RecoveryMailFailed", hash: 0x770c5f89ebf35b40) }
        static var resetAccount: String { Localization.translate(key: "Login.ResetAccount", hash: 0xc7d4aa0c5ac46af8) }
        static var resetAccountDescription: String { Localization.translate(key: "Login.ResetAccountDescription", hash: 0x9bd0fb8456356a04) }
        static var resetAccountText: String { Localization.translate(key: "Login.ResetAccountText", hash: 0x74712bdfef8cef4f) }
        static var sendSmsIfNotReceivedAppCode: String { Localization.translate(key: "Login.SendSmsIfNotReceivedAppCode", hash: 0x2bcb3414e741c4d1) }
        static var smsAppErr: String { Localization.translate(key: "Login.Sms.AppErr", hash: 0x74973432f341e6d1) }
        static var smsAppErrGotoSite: String { Localization.translate(key: "Login.Sms.AppErr.GotoSite", hash: 0xae398222839b8a17) }
        static func willCall(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Login.willCall", hash: 0x0a01a89c0cf2ccae, [p1, p2]) }
        static func willSendSms(_ p1: Int, _ p2: String) -> String { Localization.translate(key: "Login.willSendSms", hash: 0xdd0ad088e58f6b45, [p1, p2]) }
        static var wrongPhraseError: String { Localization.translate(key: "Login.WrongPhraseError", hash: 0xc79e392a8a10bb12) }
    }

    enum loginWidget {
        static var allow: String { Localization.translate(key: "LoginWidget.Allow", hash: 0x5c2bb1970ac7b647) }
        static var allowMessages: String { Localization.translate(key: "LoginWidget.AllowMessages", hash: 0xd67af8a646b420e8) }
        static var cancel: String { Localization.translate(key: "LoginWidget.Cancel", hash: 0x83bc69385acf2c2b) }
        static var confirmationTapNumber: String { Localization.translate(key: "LoginWidget.Confirmation.TapNumber", hash: 0x9462a242457685e9) }
        static var confirmationVerifyIdentity: String { Localization.translate(key: "LoginWidget.Confirmation.VerifyIdentity", hash: 0x0694707edf22697d) }
        static var deny: String { Localization.translate(key: "LoginWidget.Deny", hash: 0x2d886ea5bfec68f0) }
        static var device: String { Localization.translate(key: "LoginWidget.Device", hash: 0x6d3765f36338b7cf) }
        static var ipAddress: String { Localization.translate(key: "LoginWidget.IPAddress", hash: 0xbf4520426f93979d) }
        static var logIn: String { Localization.translate(key: "LoginWidget.LogIn", hash: 0x089fbc7c026061b0) }
        static func logInTo(_ p1: String) -> String { Localization.translate(key: "LoginWidget.LogInTo", hash: 0xdb1d12f5938dcc9d, [p1]) }
        static func logInToApp(_ p1: String) -> String { Localization.translate(key: "LoginWidget.LogInToApp", hash: 0x17a6991063347e38, [p1]) }
        static func loggedInNoPhone(_ p1: String) -> String { Localization.translate(key: "LoginWidget.LoggedInNoPhone", hash: 0xf91e1eed9840a10b, [p1]) }
        static func loggedInSuccess(_ p1: String) -> String { Localization.translate(key: "LoginWidget.LoggedInSuccess", hash: 0x4df4a048f87d70a9, [p1]) }
        static var loginAttemptInfo: String { Localization.translate(key: "LoginWidget.LoginAttemptInfo", hash: 0x9e3a5d085554aca1) }
        static func permissionApplyTo(_ p1: String) -> String { Localization.translate(key: "LoginWidget.PermissionApplyTo", hash: 0xf8dcdabe062dcc2a, [p1]) }
        static var permissionInfo: String { Localization.translate(key: "LoginWidget.PermissionInfo", hash: 0x46b9a52a6580b3a2) }
        static var permissionPhone: String { Localization.translate(key: "LoginWidget.PermissionPhone", hash: 0xe1d75aa4ee646568) }
        static func phoneAccessInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "LoginWidget.PhoneAccessInfo", hash: 0x02719acd3f4300f0, [p1, p2]) }
        static var phoneNumber: String { Localization.translate(key: "LoginWidget.PhoneNumber", hash: 0xad00c617bef0acfe) }
        static func tryAgain(_ p1: String) -> String { Localization.translate(key: "LoginWidget.TryAgain", hash: 0xc127cd84b728f5ed, [p1]) }
        static var unverifiedApp: String { Localization.translate(key: "LoginWidget.UnverifiedApp", hash: 0x20dfb65c02099d66) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum proxySettings {
        static var title: String { Localization.translate(key: "ProxySettings.Title", hash: 0x699d400e91372131) }
    }

    enum termsOfService {
        static var acceptConfirmAge: String { Localization.translate(key: "TermsOfService.Accept.ConfirmAge", hash: 0x33e7608cfddfbdd3) }
        static func confirmAge(_ p1: String) -> String { Localization.translate(key: "TermsOfService.ConfirmAge", hash: 0xd2c6ee82ed0cb619, [p1]) }
        static var disagreeOK: String { Localization.translate(key: "TermsOfService.Disagree.OK", hash: 0xea09e881bf2d48d7) }
        static var disagreeText: String { Localization.translate(key: "TermsOfService.Disagree.Text", hash: 0x862e04a9b79725b4) }
        static var disagreeTextLast: String { Localization.translate(key: "TermsOfService.Disagree.Text.Last", hash: 0x30e016e033504169) }
        static var disagreeTextLastOK: String { Localization.translate(key: "TermsOfService.Disagree.Text.Last.OK", hash: 0x89dcf82c9d2e1e70) }
        static func proceedBot(_ p1: String) -> String { Localization.translate(key: "TermsOfService.ProceedBot", hash: 0x2a716d80c5734220, [p1]) }
        static var title: String { Localization.translate(key: "TermsOfService.Title", hash: 0xd823b5d554adccc9) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func minutes(_ p1: Int) -> String { Localization.translate(key: "Timer.Minutes_other", pluralHashes: .init(zeroHolder: 0x60dca7bd1b58b59c, zero: 0x89a0565d8852bc1e, one: 0xcd31783c26ae6081, two: 0x1e2ba0bdc70b746f, few: 0x46b0c2a213e9cd49, many: 0xd6366cf5152b0f83, other: 0x70232a9f537f4be6), [p1]) }
    }

    enum twoStepAuth {
        static var emailCodeExpired: String { Localization.translate(key: "TwoStepAuth.EmailCodeExpired", hash: 0xb6d3f1fc79bce286) }
        static var emailCodeInvalid: String { Localization.translate(key: "TwoStepAuth.EmailCodeInvalid", hash: 0x5606ecc629025663) }
    }

    enum unscoped {
        static var passwordHashInvalid: String { Localization.translate(key: "PASSWORD_HASH_INVALID", hash: 0x69d619d6d13d16d2) }
        static var phoneCodeExpired: String { Localization.translate(key: "PHONE_CODE_EXPIRED", hash: 0x5b3c045abec3a4c6) }
        static var phoneCodeInvalid: String { Localization.translate(key: "PHONE_CODE_INVALID", hash: 0xdb3b054de362dff0) }
        static var phoneNumberInvalid: String { Localization.translate(key: "PHONE_NUMBER_INVALID", hash: 0xc0d43732e3ca7f8d) }
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum update {
        static var updateTelegram: String { Localization.translate(key: "Update.UpdateTelegram", hash: 0x8e351ca0a67120f6) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonHide: String { Localization.translate(key: "VoiceOver.Common.Hide", hash: 0x6213a2b54d9898ef) }
        static var commonProfilePhoto: String { Localization.translate(key: "VoiceOver.Common.ProfilePhoto", hash: 0x6b5c1731ea40ab68) }
        static var commonShow: String { Localization.translate(key: "VoiceOver.Common.Show", hash: 0x1deee0079c6148d3) }
        static var loginPassword: String { Localization.translate(key: "VoiceOver.Login.Password", hash: 0x5e86975397e2f5ac) }
        static var loginPhoneCountryCode: String { Localization.translate(key: "VoiceOver.Login.PhoneCountryCode", hash: 0xf8e7a2a7b2fa8bac) }
        static var loginPhoneNumber: String { Localization.translate(key: "VoiceOver.Login.PhoneNumber", hash: 0x37fc2681d71090fa) }
        static var loginQRCode: String { Localization.translate(key: "VoiceOver.Login.QRCode", hash: 0x4a9e1cc6e1c668ce) }
    }
}
