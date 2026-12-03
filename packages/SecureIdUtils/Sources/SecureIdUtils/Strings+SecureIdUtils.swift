import Foundation
import Localization

enum L {
    enum secureId {
        static var addBankStatement: String { Localization.translate(key: "SecureId.Add.BankStatement", hash: 0x02145a846e1516a0) }
        static var addDriverLicense: String { Localization.translate(key: "SecureId.Add.DriverLicense", hash: 0xbc3822eaa657ddf8) }
        static var addID: String { Localization.translate(key: "SecureId.Add.ID", hash: 0xe500481ebb7b2410) }
        static var addInternalPassport: String { Localization.translate(key: "SecureId.Add.InternalPassport", hash: 0x4ed49f888b6fe4a3) }
        static var addPassport: String { Localization.translate(key: "SecureId.Add.Passport", hash: 0xec4196c3e8b371f6) }
        static var addPassportRegistration: String { Localization.translate(key: "SecureId.Add.PassportRegistration", hash: 0x04272ddb9dbe874a) }
        static var addPersonalDetails: String { Localization.translate(key: "SecureId.Add.PersonalDetails", hash: 0x811880146026b98e) }
        static var addResidentialAddress: String { Localization.translate(key: "SecureId.Add.ResidentialAddress", hash: 0x82ed24633e5c9e4c) }
        static var addTemporaryRegistration: String { Localization.translate(key: "SecureId.Add.TemporaryRegistration", hash: 0x928a9bb0c3558456) }
        static var addTenancyAgreement: String { Localization.translate(key: "SecureId.Add.TenancyAgreement", hash: 0x7635808fea8e3bfd) }
        static var addUtilityBill: String { Localization.translate(key: "SecureId.Add.UtilityBill", hash: 0x6081482fe031137e) }
        static var editBankStatement: String { Localization.translate(key: "SecureId.Edit.BankStatement", hash: 0x05f5463092fe11ba) }
        static var editDriverLicense: String { Localization.translate(key: "SecureId.Edit.DriverLicense", hash: 0x5b442533bd3e5ab3) }
        static var editID: String { Localization.translate(key: "SecureId.Edit.ID", hash: 0xd54810a781d4059a) }
        static var editInternalPassport: String { Localization.translate(key: "SecureId.Edit.InternalPassport", hash: 0xc39a64486a9d933b) }
        static var editPassport: String { Localization.translate(key: "SecureId.Edit.Passport", hash: 0x844bcbea9ceb7966) }
        static var editPassportRegistration: String { Localization.translate(key: "SecureId.Edit.PassportRegistration", hash: 0xe524c233f2a8acfa) }
        static var editPersonalDetails: String { Localization.translate(key: "SecureId.Edit.PersonalDetails", hash: 0xe9f22b450aed11f3) }
        static var editResidentialAddress: String { Localization.translate(key: "SecureId.Edit.ResidentialAddress", hash: 0xaf84f894e2ff233f) }
        static var editTemporaryRegistration: String { Localization.translate(key: "SecureId.Edit.TemporaryRegistration", hash: 0x03c1742c1fdb8a71) }
        static var editTenancyAgreement: String { Localization.translate(key: "SecureId.Edit.TenancyAgreement", hash: 0x00455dc44e19953c) }
        static var editUtilityBill: String { Localization.translate(key: "SecureId.Edit.UtilityBill", hash: 0xa83f082730ee0cb7) }
        static var emptyDescriptionAddress: String { Localization.translate(key: "SecureId.EmptyDescription.Address", hash: 0x11e27d160de8728e) }
        static var emptyDescriptionBankStatement: String { Localization.translate(key: "SecureId.EmptyDescription.BankStatement", hash: 0x7f5d3afede2b1550) }
        static var emptyDescriptionDriversLicense: String { Localization.translate(key: "SecureId.EmptyDescription.DriversLicense", hash: 0x7f9bb3b07da14005) }
        static var emptyDescriptionIdentityCard: String { Localization.translate(key: "SecureId.EmptyDescription.IdentityCard", hash: 0x6db3e2a23bce533b) }
        static var emptyDescriptionInternalPassport: String { Localization.translate(key: "SecureId.EmptyDescription.InternalPassport", hash: 0x1f0502b0232c4ebc) }
        static var emptyDescriptionPassport: String { Localization.translate(key: "SecureId.EmptyDescription.Passport", hash: 0xbcdd84477755e54e) }
        static var emptyDescriptionPassportRegistration: String { Localization.translate(key: "SecureId.EmptyDescription.PassportRegistration", hash: 0x4847bbdac514713a) }
        static var emptyDescriptionPersonalDetails: String { Localization.translate(key: "SecureId.EmptyDescription.PersonalDetails", hash: 0x8e5a35452c58bae8) }
        static var emptyDescriptionTemporaryRegistration: String { Localization.translate(key: "SecureId.EmptyDescription.TemporaryRegistration", hash: 0x1a22a4a96adf974b) }
        static var emptyDescriptionTenancyAgreement: String { Localization.translate(key: "SecureId.EmptyDescription.TenancyAgreement", hash: 0x68db42ef5be97393) }
        static var emptyDescriptionUtilityBill: String { Localization.translate(key: "SecureId.EmptyDescription.UtilityBill", hash: 0x37bc27fd9911e768) }
        static var genderFemale: String { Localization.translate(key: "SecureId.Gender.Female", hash: 0xbdc1e77d56dc8e57) }
        static var genderMale: String { Localization.translate(key: "SecureId.Gender.Male", hash: 0xf25f92f27da80203) }
        static var requestPermissionBankStatement: String { Localization.translate(key: "SecureId.Request.Permission.BankStatement", hash: 0x3d0f9b0fa56dd3c0) }
        static var requestPermissionDriversLicense: String { Localization.translate(key: "SecureId.Request.Permission.DriversLicense", hash: 0x2a1dadc9f5abc581) }
        static var requestPermissionEmail: String { Localization.translate(key: "SecureId.Request.Permission.Email", hash: 0x09f39b690a8b1720) }
        static var requestPermissionEmailEmpty: String { Localization.translate(key: "SecureId.Request.Permission.Email.Empty", hash: 0x62b4f512bcf2254a) }
        static var requestPermissionIDCard: String { Localization.translate(key: "SecureId.Request.Permission.IDCard", hash: 0xf6c02a534489fe4c) }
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
        static var uploadFront: String { Localization.translate(key: "SecureId.Upload.Front", hash: 0x4c587ff31257eac0) }
        static var uploadMain: String { Localization.translate(key: "SecureId.Upload.Main", hash: 0xcbb693cb7fcbff82) }
        static var uploadReverse: String { Localization.translate(key: "SecureId.Upload.Reverse", hash: 0x57a257128e4aa985) }
    }
}
