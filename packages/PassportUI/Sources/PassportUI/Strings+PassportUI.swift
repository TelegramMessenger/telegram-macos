import Foundation
import Localization

enum L {
    enum alert {
        static var confirmDiscard: String { Localization.translate(key: "Alert.Confirm.Discard", hash: 0x8f619dc30e9544b0) }
        static var confirmStop: String { Localization.translate(key: "Alert.Confirm.Stop", hash: 0x44c867a12ec85c5a) }
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum inputData {
        static var dateDayPlaceholder1: String { Localization.translate(key: "InputData.Date.Day.Placeholder1", hash: 0x4c68ef843213f121) }
        static var dateMonthPlaceholder1: String { Localization.translate(key: "InputData.Date.Month.Placeholder1", hash: 0xe09134934d267f24) }
        static var dateYearPlaceholder1: String { Localization.translate(key: "InputData.Date.Year.Placeholder1", hash: 0x6a609a69aed51ced) }
    }

    enum login {
        static var codePlaceholder: String { Localization.translate(key: "Login.codePlaceholder", hash: 0x310df07b943585c8) }
        static var countryLabel: String { Localization.translate(key: "Login.countryLabel", hash: 0x45415ddd08adc262) }
        static var invalidCountryCode: String { Localization.translate(key: "Login.InvalidCountryCode", hash: 0x15d471de5809d3aa) }
        static var passwordForgot: String { Localization.translate(key: "Login.PasswordForgot", hash: 0xce9b2257839eeb7f) }
        static var phoneFieldPlaceholder: String { Localization.translate(key: "Login.phoneFieldPlaceholder", hash: 0x95dee992cd5be2aa) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var next: String { Localization.translate(key: "Navigation.Next", hash: 0xc0c0e8a8b69c8b4c) }
    }

    enum passport {
        static var resetPasswordConfirmHeader: String { Localization.translate(key: "Passport.ResetPassword.Confirm.Header", hash: 0x6ce363bfb8008e74) }
        static var resetPasswordConfirmOK: String { Localization.translate(key: "Passport.ResetPassword.Confirm.OK", hash: 0xc70159d7694179d4) }
        static var resetPasswordConfirmText: String { Localization.translate(key: "Passport.ResetPassword.Confirm.Text", hash: 0x74d2a766c7ddac83) }
    }

    enum secureId {
        static func acceptHelp(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SecureId.Accept.Help", hash: 0xc214d95ebdf85ad2, [p1, p2]) }
        static func acceptPolicy(_ p1: String) -> String { Localization.translate(key: "SecureId.Accept.Policy", hash: 0x1c42481bf4feeda3, [p1]) }
        static var addressCityInputPlaceholder: String { Localization.translate(key: "SecureId.Address.City.InputPlaceholder", hash: 0xac63949457a76fe3) }
        static var addressCityPlaceholder: String { Localization.translate(key: "SecureId.Address.City.Placeholder", hash: 0x88ba8cd091a6a106) }
        static var addressCountryPlaceholder: String { Localization.translate(key: "SecureId.Address.Country.Placeholder", hash: 0x23829c52f30ada0a) }
        static var addressHeader: String { Localization.translate(key: "SecureId.Address.Header", hash: 0x9c95b1e2955a85fa) }
        static var addressPostcodeInputPlaceholder: String { Localization.translate(key: "SecureId.Address.Postcode.InputPlaceholder", hash: 0x078436bd4c8d7926) }
        static var addressPostcodePlaceholder: String { Localization.translate(key: "SecureId.Address.Postcode.Placeholder", hash: 0xe04ccc4978125959) }
        static var addressRegionInputPlaceholder: String { Localization.translate(key: "SecureId.Address.Region.InputPlaceholder", hash: 0xa0cf9dd4454e6f4f) }
        static var addressRegionPlaceholder: String { Localization.translate(key: "SecureId.Address.Region.Placeholder", hash: 0x3f4813f927590ba9) }
        static func addressScans(_ p1: Int) -> String { Localization.translate(key: "SecureId.Address.Scans_other", pluralHashes: .init(zeroHolder: 0x3c6f3b2ce4de75a9, zero: 0x582ae97d743b9721, one: 0x6008972ba6c8958b, two: 0x336a643970663e1f, few: 0x7dc9d68a4cb77803, many: 0x043eefb59c663085, other: 0x675742382cc6b4ed), [p1]) }
        static var addressStreet1InputPlaceholder: String { Localization.translate(key: "SecureId.Address.Street1.InputPlaceholder", hash: 0x356f0aade3331994) }
        static var addressStreetInputPlaceholder: String { Localization.translate(key: "SecureId.Address.Street.InputPlaceholder", hash: 0x8870ca3e6891bfdf) }
        static var addressStreetPlaceholder: String { Localization.translate(key: "SecureId.Address.Street.Placeholder", hash: 0xf8cdecadb7fcf94e) }
        static var confirmCancel: String { Localization.translate(key: "SecureId.Confirm.Cancel", hash: 0x1789dc5926ebd5ea) }
        static var confirmDeleteAddress: String { Localization.translate(key: "SecureId.Confirm.DeleteAddress", hash: 0xedf8c3f2d8fd287a) }
        static var confirmDeleteDocument: String { Localization.translate(key: "SecureId.Confirm.DeleteDocument", hash: 0xa542d450ec96e441) }
        static var createPasswordDescription: String { Localization.translate(key: "SecureId.CreatePassword.Description", hash: 0x4cae225b7310328a) }
        static var createPasswordEmailDescription: String { Localization.translate(key: "SecureId.CreatePassword.Email.Description", hash: 0x241db9e1af29689e) }
        static var createPasswordEmailHeader: String { Localization.translate(key: "SecureId.CreatePassword.Email.Header", hash: 0xc0747a6e555cae24) }
        static var createPasswordEmailInputPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.Email.InputPlaceholder", hash: 0xb93632cc294a26d3) }
        static var createPasswordEmailPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.Email.Placeholder", hash: 0x715b0eb15a31b5eb) }
        static var createPasswordHeader: String { Localization.translate(key: "SecureId.CreatePassword.Header", hash: 0x019aa90ff623d19b) }
        static var createPasswordHintHeader: String { Localization.translate(key: "SecureId.CreatePassword.Hint.Header", hash: 0x764943b16d08d61f) }
        static var createPasswordHintInputPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.Hint.InputPlaceholder", hash: 0xfd87167e607d891b) }
        static var createPasswordHintPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.Hint.Placeholder", hash: 0x69f0f85311510e00) }
        static var createPasswordIntro: String { Localization.translate(key: "SecureId.CreatePassword.Intro", hash: 0xa0cd2f0af21b8651) }
        static func createPasswordIntroHeader(_ p1: String) -> String { Localization.translate(key: "SecureId.CreatePassword.Intro.Header", hash: 0xe8a99c3250711e23, [p1]) }
        static var createPasswordPasswordInputPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.PasswordInputPlaceholder", hash: 0x14ba397b4d4badeb) }
        static var createPasswordPasswordPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.PasswordPlaceholder", hash: 0x4fae813a5d13714f) }
        static var createPasswordRePasswordInputPlaceholder: String { Localization.translate(key: "SecureId.CreatePassword.RePasswordInputPlaceholder", hash: 0x9466bce0eb520b32) }
        static var createPasswordTitle: String { Localization.translate(key: "SecureId.CreatePassword.Title", hash: 0x26b4546e0c96e0cf) }
        static var deleteAddress: String { Localization.translate(key: "SecureId.DeleteAddress", hash: 0x55c8989225f35a89) }
        static var deleteConfirmPersonalDetails: String { Localization.translate(key: "SecureId.Delete.Confirm.PersonalDetails", hash: 0x2264a37e61c574af) }
        static var deleteIdentity: String { Localization.translate(key: "SecureId.DeleteIdentity", hash: 0x098db44e73607f7e) }
        static var deletePassport: String { Localization.translate(key: "SecureId.DeletePassport", hash: 0x0f8cdfff94b156b5) }
        static var deletePersonalDetails: String { Localization.translate(key: "SecureId.Delete.PersonalDetails", hash: 0xdafa313dac58b4eb) }
        static var discardChangesHeader: String { Localization.translate(key: "SecureId.DiscardChanges.Header", hash: 0x3269f95955edc3aa) }
        static var discardChangesText: String { Localization.translate(key: "SecureId.DiscardChanges.Text", hash: 0x64e8062c9e4ea044) }
        static var email: String { Localization.translate(key: "SecureId.Email", hash: 0xd9ad63e22c25e197) }
        static var emailActivateCodeInputPlaceholder: String { Localization.translate(key: "SecureId.EmailActivate.Code.InputPlaceholder", hash: 0xa9d84920fa2526dd) }
        static var emailActivateCodePlaceholder: String { Localization.translate(key: "SecureId.EmailActivate.Code.Placeholder", hash: 0x1264dcb0311daa60) }
        static func emailActivateDescription(_ p1: String) -> String { Localization.translate(key: "SecureId.EmailActivate.Description", hash: 0xa7d4a7243e60ddc2, [p1]) }
        static var emailEmailInputPlaceholder: String { Localization.translate(key: "SecureId.Email.Email.InputPlaceholder", hash: 0x05c6697a9ff7b086) }
        static var emailEmailPlaceholder: String { Localization.translate(key: "SecureId.Email.Email.Placeholder", hash: 0x2eee57c2f80c8c32) }
        static func emailUseSame(_ p1: String) -> String { Localization.translate(key: "SecureId.Email.UseSame", hash: 0xa21e6c52ba97179b, [p1]) }
        static var emailUseSameDesc: String { Localization.translate(key: "SecureId.Email.UseSame.Desc", hash: 0xf12edf21410d25a7) }
        static var emptyDescriptionAddress: String { Localization.translate(key: "SecureId.EmptyDescription.Address", hash: 0x11e27d160de8728e) }
        static var emptyDescriptionPersonalDetails: String { Localization.translate(key: "SecureId.EmptyDescription.PersonalDetails", hash: 0x8e5a35452c58bae8) }
        static var errorScansLimit: String { Localization.translate(key: "SecureId.Error.ScansLimit", hash: 0xb10403dd4adc320b) }
        static func fileUploadProgress(_ p1: String) -> String { Localization.translate(key: "SecureId.FileUpload.Progress", hash: 0xed7ebda7672fb6ca, [p1]) }
        static var forgotPasswordNoEmail: String { Localization.translate(key: "SecureId.forgotPassword.NoEmail", hash: 0x7aa374669add49a2) }
        static var genderFemale: String { Localization.translate(key: "SecureId.Gender.Female", hash: 0xbdc1e77d56dc8e57) }
        static var genderMale: String { Localization.translate(key: "SecureId.Gender.Male", hash: 0xf25f92f27da80203) }
        static var identityCardIdInputPlaceholder: String { Localization.translate(key: "SecureId.Identity.CardId.InputPlaceholder", hash: 0x4e7dd46b53c2211b) }
        static var identityCardIdPlaceholder: String { Localization.translate(key: "SecureId.Identity.CardId.Placeholder", hash: 0x2ec99545509f17ef) }
        static var identityDocument: String { Localization.translate(key: "SecureId.IdentityDocument", hash: 0xd232b3b44c3b41db) }
        static var identityDocumentDetailsHeader: String { Localization.translate(key: "SecureId.Identity.DocumentDetailsHeader", hash: 0x2caa2a9f50f88f67) }
        static var identityInputPlaceholderFirstName: String { Localization.translate(key: "SecureId.Identity.InputPlaceholder.FirstName", hash: 0x12956c4700cbff35) }
        static var identityInputPlaceholderLastName: String { Localization.translate(key: "SecureId.Identity.InputPlaceholder.LastName", hash: 0xca485281c3ad747a) }
        static var identityInputPlaceholderMiddleName: String { Localization.translate(key: "SecureId.Identity.InputPlaceholder.MiddleName", hash: 0x54a43afa5d4ccbd5) }
        static var identityLicenseInputPlaceholder: String { Localization.translate(key: "SecureId.Identity.License.InputPlaceholder", hash: 0xc2b5e72fc1273a80) }
        static var identityLicensePlaceholder: String { Localization.translate(key: "SecureId.Identity.License.Placeholder", hash: 0x97465bd4ceaf7aa0) }
        static var identityNameInLatine: String { Localization.translate(key: "SecureId.Identity.NameInLatine", hash: 0xe5d95f6faa5fa8b4) }
        static var identityPassportInputPlaceholder: String { Localization.translate(key: "SecureId.Identity.Passport.InputPlaceholder", hash: 0x66daf4ed8b11240c) }
        static var identityPassportPlaceholder: String { Localization.translate(key: "SecureId.Identity.Passport.Placeholder", hash: 0xbbb1f7400fee9e62) }
        static var identityPlaceholderBirthday: String { Localization.translate(key: "SecureId.Identity.Placeholder.Birthday", hash: 0x887f1a59c835ff46) }
        static var identityPlaceholderCitizenship: String { Localization.translate(key: "SecureId.Identity.Placeholder.Citizenship", hash: 0x0d099e69736b362c) }
        static var identityPlaceholderExpiryDate: String { Localization.translate(key: "SecureId.Identity.Placeholder.ExpiryDate", hash: 0x40db6dedb43ca6ba) }
        static var identityPlaceholderFirstName: String { Localization.translate(key: "SecureId.Identity.Placeholder.FirstName", hash: 0x12a5c2193121aa40) }
        static var identityPlaceholderGender: String { Localization.translate(key: "SecureId.Identity.Placeholder.Gender", hash: 0x0a7740703b9f15f5) }
        static var identityPlaceholderLastName: String { Localization.translate(key: "SecureId.Identity.Placeholder.LastName", hash: 0x61bfe83e0ce761d8) }
        static var identityPlaceholderMiddleName: String { Localization.translate(key: "SecureId.Identity.Placeholder.MiddleName", hash: 0x479212c500eeffa5) }
        static var identityPlaceholderResidence: String { Localization.translate(key: "SecureId.Identity.Placeholder.Residence", hash: 0xaf9e5c6be4053db1) }
        static var identityScanDescription: String { Localization.translate(key: "SecureId.IdentityScan.Description", hash: 0xe0a81c9321c5cd2d) }
        static var identitySelfie: String { Localization.translate(key: "SecureId.Identity.Selfie", hash: 0xb4e1851c599bed51) }
        static var info: String { Localization.translate(key: "SecureId.Info", hash: 0x07595a296f852389) }
        static var infoDeletePassport: String { Localization.translate(key: "SecureId.Info.DeletePassport", hash: 0x0729a57f2e2c76d0) }
        static var infoMore: String { Localization.translate(key: "SecureId.Info.More", hash: 0xba6019eeeff9a360) }
        static var infoTitle: String { Localization.translate(key: "SecureId.Info.Title", hash: 0x471334c1449bc463) }
        static var inputErrorLatinOnly: String { Localization.translate(key: "SecureId.InputError.LatinOnly", hash: 0x860bc8205bb91f8a) }
        static var insertPasswordDescription: String { Localization.translate(key: "SecureId.InsertPassword.Description", hash: 0x95d6e366080a0bfb) }
        static var insertPasswordNext: String { Localization.translate(key: "SecureId.InsertPassword.Next", hash: 0x750e514484ded4e5) }
        static var insertPasswordPassword: String { Localization.translate(key: "SecureId.InsertPassword.Password", hash: 0xa0f870616f8d01e5) }
        static var insertPasswordSettingsDescription: String { Localization.translate(key: "SecureId.InsertPassword.Settings.Description", hash: 0x44eeb4bd9bd39a74) }
        static var installEmailTitle: String { Localization.translate(key: "SecureId.InstallEmail.Title", hash: 0x60c0d00b31662a1e) }
        static var installPhoneTitle: String { Localization.translate(key: "SecureId.InstallPhone.Title", hash: 0x371a9ad989478b38) }
        static var mismatchDeleteAll: String { Localization.translate(key: "SecureId.Mismatch.DeleteAll", hash: 0x474d2914fceb3bdc) }
        static var mismatchTitle: String { Localization.translate(key: "SecureId.Mismatch.Title", hash: 0x1a70c6a0d1b4f4b3) }
        static var nameNativeDescEmpty: String { Localization.translate(key: "SecureId.NameNative.Desc.Empty", hash: 0x100dc1230164092c) }
        static func nameNativeDescLanguage(_ p1: String) -> String { Localization.translate(key: "SecureId.NameNative.Desc.Language", hash: 0xcfa244132f879267, [p1]) }
        static func nameNativeHeader(_ p1: String) -> String { Localization.translate(key: "SecureId.NameNative.Header", hash: 0xf6efdf3fea73f49e, [p1]) }
        static var nameNativeHeaderEmpty: String { Localization.translate(key: "SecureId.NameNative.HeaderEmpty", hash: 0xf801926aa0a0ed8f) }
        static var passwordErrorInvalid: String { Localization.translate(key: "SecureId.Password.Error.Invalid", hash: 0xc3d31c4717d5e06b) }
        static var passwordErrorLimit: String { Localization.translate(key: "SecureId.Password.Error.Limit", hash: 0xab6454099f7ae099) }
        static var phoneNumber: String { Localization.translate(key: "SecureId.PhoneNumber", hash: 0xaea7fb7c530b8952) }
        static func phoneNumberConfirmCodeDesc(_ p1: String) -> String { Localization.translate(key: "SecureId.PhoneNumber.ConfirmCode.Desc", hash: 0x9ea5e7045cd0c70d, [p1]) }
        static var phoneNumberConfirmCodeInputPlaceholder: String { Localization.translate(key: "SecureId.PhoneNumber.ConfirmCode.InputPlaceholder", hash: 0xb556015229e12141) }
        static var phoneNumberConfirmCodePlaceholder: String { Localization.translate(key: "SecureId.PhoneNumber.ConfirmCode.Placeholder", hash: 0x3f8e3d28fde00b97) }
        static var phoneNumberHeader: String { Localization.translate(key: "SecureId.PhoneNumber.Header", hash: 0x714d0d878a422c60) }
        static var phoneNumberNote: String { Localization.translate(key: "SecureId.PhoneNumber.Note", hash: 0x97d07568a6f81e42) }
        static func phoneNumberUseSame(_ p1: String) -> String { Localization.translate(key: "SecureId.PhoneNumber.UseSame", hash: 0x5ef85db08fb1cc50, [p1]) }
        static var phoneNumberUseSameDesc: String { Localization.translate(key: "SecureId.PhoneNumber.UseSame.Desc", hash: 0xba2df684f9abdfb8) }
        static var recoverPassword: String { Localization.translate(key: "SecureId.RecoverPassword", hash: 0xc9dd1bea64a132b6) }
        static var removeEmail: String { Localization.translate(key: "SecureId.RemoveEmail", hash: 0x2c8cf88ad9aae9cc) }
        static var removePhoneNumber: String { Localization.translate(key: "SecureId.RemovePhoneNumber", hash: 0x5960f9346c32a3f3) }
        static var requestAccept: String { Localization.translate(key: "SecureId.Request.Accept", hash: 0x847cd9099c9ea494) }
        static var requestCreatePassword: String { Localization.translate(key: "SecureId.Request.CreatePassword", hash: 0xecbc43dba8f6f3da) }
        static func requestHeader1(_ p1: String) -> String { Localization.translate(key: "SecureId.Request.Header1", hash: 0x6613a9280c33a879, [p1]) }
        static var requestPermissionAddressEmpty: String { Localization.translate(key: "SecureId.Request.Permission.Address.Empty", hash: 0xcce018bcf760c174) }
        static var requestPermissionBankStatement: String { Localization.translate(key: "SecureId.Request.Permission.BankStatement", hash: 0x3d0f9b0fa56dd3c0) }
        static var requestPermissionDriversLicense: String { Localization.translate(key: "SecureId.Request.Permission.DriversLicense", hash: 0x2a1dadc9f5abc581) }
        static var requestPermissionEmail: String { Localization.translate(key: "SecureId.Request.Permission.Email", hash: 0x09f39b690a8b1720) }
        static var requestPermissionEmailEmpty: String { Localization.translate(key: "SecureId.Request.Permission.Email.Empty", hash: 0x62b4f512bcf2254a) }
        static var requestPermissionIDCard: String { Localization.translate(key: "SecureId.Request.Permission.IDCard", hash: 0xf6c02a534489fe4c) }
        static var requestPermissionIdentityDocument: String { Localization.translate(key: "SecureId.Request.Permission.IdentityDocument", hash: 0xeb196c5914fec11b) }
        static var requestPermissionIdentityEmpty: String { Localization.translate(key: "SecureId.Request.Permission.Identity.Empty", hash: 0xcf1c8283fb72cc81) }
        static var requestPermissionInternalPassport: String { Localization.translate(key: "SecureId.Request.Permission.InternalPassport", hash: 0x23353c3ff1b49554) }
        static var requestPermissionPassport: String { Localization.translate(key: "SecureId.Request.Permission.Passport", hash: 0xae1e44f2a006980c) }
        static var requestPermissionPassportRegistration: String { Localization.translate(key: "SecureId.Request.Permission.PassportRegistration", hash: 0xc93f8173ed28b936) }
        static var requestPermissionPersonalDetails: String { Localization.translate(key: "SecureId.Request.Permission.PersonalDetails", hash: 0x837c51e4c04b0e6e) }
        static var requestPermissionPhone: String { Localization.translate(key: "SecureId.Request.Permission.Phone", hash: 0x5b342612539cf1b0) }
        static var requestPermissionPhoneEmpty: String { Localization.translate(key: "SecureId.Request.Permission.Phone.Empty", hash: 0xe24bda20e049cbf3) }
        static var requestPermissionResidentialAddress: String { Localization.translate(key: "SecureId.Request.Permission.ResidentialAddress", hash: 0x10952dbc66245899) }
        static var requestPermissionTemporaryRegistration: String { Localization.translate(key: "SecureId.Request.Permission.TemporaryRegistration", hash: 0x14556db0c5943586) }
        static var requestPermissionTenancyAgreement: String { Localization.translate(key: "SecureId.Request.Permission.TenancyAgreement", hash: 0x498bebbb02589c60) }
        static var requestPermissionUtilityBill: String { Localization.translate(key: "SecureId.Request.Permission.UtilityBill", hash: 0xfe99b24699c068f5) }
        static func requestTwoDocumentsTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SecureId.Request.TwoDocuments.Title", hash: 0xcee447e70aede5df, [p1, p2]) }
        static var requestUploadSelfie: String { Localization.translate(key: "SecureId.Request.Upload.Selfie", hash: 0x16e10b8587ad8b0a) }
        static var requestUploadTranslation: String { Localization.translate(key: "SecureId.Request.Upload.Translation", hash: 0x69be75496f848ac9) }
        static var requestedInformationHeader: String { Localization.translate(key: "SecureId.RequestedInformation.Header", hash: 0x9e1fd7a74758ed16) }
        static var residentialAddress: String { Localization.translate(key: "SecureId.ResidentialAddress", hash: 0x4a65c5f77f1e57fa) }
        static func scanNumber(_ p1: Int) -> String { Localization.translate(key: "SecureId.ScanNumber", hash: 0xddfcb5ce82f6cfaf, [p1]) }
        static var scansHeader: String { Localization.translate(key: "SecureId.Scans.Header", hash: 0xe10570f0332607a1) }
        static var translationDesc: String { Localization.translate(key: "SecureId.Translation.Desc", hash: 0x05e0478aff2329d7) }
        static var translationHeader: String { Localization.translate(key: "SecureId.Translation.Header", hash: 0xfb7e881ccf911720) }
        static var uploadAdditionalScan: String { Localization.translate(key: "SecureId.UploadAdditionalScan", hash: 0x75602f2f3dc3240d) }
        static var uploadFront: String { Localization.translate(key: "SecureId.Upload.Front", hash: 0x4c587ff31257eac0) }
        static var uploadMain: String { Localization.translate(key: "SecureId.Upload.Main", hash: 0xcbb693cb7fcbff82) }
        static var uploadReverse: String { Localization.translate(key: "SecureId.Upload.Reverse", hash: 0x57a257128e4aa985) }
        static var uploadScan: String { Localization.translate(key: "SecureId.UploadScan", hash: 0x91e4cc3de36f2ac1) }
        static func uploadScanMulti(_ p1: String, _ p2: String) -> String { Localization.translate(key: "SecureId.UploadScan.Multi", hash: 0x4a37b2d6aa1abb63, [p1, p2]) }
        static func uploadScanSingle(_ p1: String) -> String { Localization.translate(key: "SecureId.UploadScan.Single", hash: 0x0cbe46d87a9a4ceb, [p1]) }
        static var uploadSelfie: String { Localization.translate(key: "SecureId.Upload.Selfie", hash: 0x61c4585908c38c57) }
        static var uploadTitleFrontSide: String { Localization.translate(key: "SecureId.Upload.Title.FrontSide", hash: 0x30dc42cc7de3c9c8) }
        static var uploadTitleMainPage: String { Localization.translate(key: "SecureId.Upload.Title.MainPage", hash: 0x24a6f6d2a8fc13ba) }
        static var uploadTitleReverseSide: String { Localization.translate(key: "SecureId.Upload.Title.ReverseSide", hash: 0xe473c659383899d9) }
        static var warningDataLost: String { Localization.translate(key: "SecureId.Warning.DataLost", hash: 0x318d7c8543031e56) }
    }

    enum telegram {
        static var passportController: String { Localization.translate(key: "Telegram.PassportController", hash: 0x568beb4b968277c8) }
    }

    enum twoStep {
        static var authEmailSkip: String { Localization.translate(key: "TwoStep.AuthEmailSkip", hash: 0x0cbe22f1030d0db5) }
    }

    enum twoStepAuth {
        static var confirmationAbort: String { Localization.translate(key: "TwoStepAuth.ConfirmationAbort", hash: 0xca254b162c13ff84) }
        static var confirmationTextNew: String { Localization.translate(key: "TwoStepAuth.ConfirmationTextNew", hash: 0x71f38c108e34fc40) }
        static var emailCodeExpired: String { Localization.translate(key: "TwoStepAuth.EmailCodeExpired", hash: 0xb6d3f1fc79bce286) }
        static var emailCodeInvalid: String { Localization.translate(key: "TwoStepAuth.EmailCodeInvalid", hash: 0x5606ecc629025663) }
        static var emailInvalid: String { Localization.translate(key: "TwoStepAuth.EmailInvalid", hash: 0x18391a797049f6d8) }
        static var emailSkipAlert: String { Localization.translate(key: "TwoStepAuth.EmailSkipAlert", hash: 0xa8e954d94358bc71) }
        static var floodError: String { Localization.translate(key: "TwoStepAuth.FloodError", hash: 0x93235f5b577ac241) }
        static var recoveryCode: String { Localization.translate(key: "TwoStepAuth.RecoveryCode", hash: 0xea1f39d94ff10087) }
        static var recoveryCodeHelp: String { Localization.translate(key: "TwoStepAuth.RecoveryCodeHelp", hash: 0x88ea38b6803be6b0) }
        static func recoveryEmailUnavailableNew(_ p1: String) -> String { Localization.translate(key: "TwoStepAuth.RecoveryEmailUnavailableNew", hash: 0x4268a1488aa8468e, [p1]) }
        static var recoveryFailed: String { Localization.translate(key: "TwoStepAuth.RecoveryFailed", hash: 0xcf369b685302ca4d) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var loginPhoneCountryCode: String { Localization.translate(key: "VoiceOver.Login.PhoneCountryCode", hash: 0xf8e7a2a7b2fa8bac) }
        static var loginPhoneNumber: String { Localization.translate(key: "VoiceOver.Login.PhoneNumber", hash: 0x37fc2681d71090fa) }
    }
}
