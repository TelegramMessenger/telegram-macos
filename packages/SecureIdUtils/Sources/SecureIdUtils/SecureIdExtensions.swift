import Foundation
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import TGPassportMRZ

public extension SentSecureValueType {
    var rawValue: String {
        switch self {
        case .email:
            return L.secureId.requestPermissionEmail
        case .phone:
            return L.secureId.requestPermissionPhone
        case .passport:
            return L.secureId.requestPermissionPassport
        case .address:
            return L.secureId.requestPermissionResidentialAddress
        case .personalDetails:
            return L.secureId.requestPermissionPersonalDetails
        case .driversLicense:
            return L.secureId.requestPermissionDriversLicense
        case .utilityBill:
            return L.secureId.requestPermissionUtilityBill
        case .rentalAgreement:
            return L.secureId.requestPermissionTenancyAgreement
        case .idCard:
            return L.secureId.requestPermissionIDCard
        case .bankStatement:
            return L.secureId.requestPermissionBankStatement
        case .internalPassport:
            return L.secureId.requestPermissionInternalPassport
        case .passportRegistration:
            return L.secureId.requestPermissionPassportRegistration
        case .temporaryRegistration:
            return L.secureId.requestPermissionTemporaryRegistration
        }
    }
}

extension UpdateTwoStepVerificationPasswordResult : @retroactive Equatable {
    public static func ==(lhs: UpdateTwoStepVerificationPasswordResult, rhs: UpdateTwoStepVerificationPasswordResult) -> Bool {
        switch lhs {
        case .none:
            if case .none = rhs {
                return true
            } else {
                return false
            }
        case let .password(password, lhsPendingEmailPattern):
            if case .password(password, let rhsPendingEmailPattern) = rhs {
                return lhsPendingEmailPattern == rhsPendingEmailPattern
            } else {
                return false
            }
        }
    }
}

public extension SecureIdGender {
    static func gender(from mrz: TGPassportMRZ) -> SecureIdGender {
        switch mrz.gender.lowercased() {
        case "f":
            return .female
        default:
            return .male
        }
    }
}

public extension SecureIdRequestedFormField {
    var isIdentityField: Bool {
        switch self {
        case let .just(field):
            switch field {
            case .idCard, .passport, .driversLicense, .internalPassport:
                return true
            default:
                return false
            }
        case let .oneOf(fields):
            switch fields[0] {
            case .idCard, .passport, .driversLicense, .internalPassport:
                return true
            default:
                return false
            }
        }
    }
    
    var valueKey: SecureIdValueKey? {
        switch self {
        case let .just(field):
            return field.valueKey
        default:
            return nil
        }
    }
    
    var fieldValue: SecureIdRequestedFormFieldValue? {
        switch self {
        case let .just(field):
            return field
        default:
            return nil
        }
    }
    
    var isAddressField: Bool {
        switch self {
        case let .just(field):
            switch field {
            case .utilityBill, .bankStatement, .rentalAgreement, .passportRegistration, .temporaryRegistration:
                return true
            default:
                return false
            }
        case let .oneOf(fields):
            switch fields[0] {
            case .utilityBill, .bankStatement, .rentalAgreement, .passportRegistration, .temporaryRegistration:
                return true
            default:
                return false
            }
        }
    }
}

public extension SecureIdForm {
    func searchContext(for field: SecureIdRequestedFormFieldValue) -> SecureIdValueWithContext? {
         let index = values.firstIndex(where: { context -> Bool in
            switch context.value {
            case .address:
                if case .address = field {
                    return true
                } else {
                    return false
                }
            case .bankStatement:
                if case .bankStatement = field {
                    return true
                } else {
                    return false
                }
            case .driversLicense:
                if case .driversLicense = field {
                    return true
                } else {
                    return false
                }
            case .idCard:
                if case .idCard = field {
                    return true
                } else {
                    return false
                }
            case .passport:
                if case .passport = field {
                    return true
                } else {
                    return false
                }
            case .personalDetails:
                if case .personalDetails = field {
                    return true
                } else {
                    return false
                }
            case .rentalAgreement:
                if case .rentalAgreement = field {
                    return true
                } else {
                    return false
                }
            case .utilityBill:
                if case .utilityBill = field {
                    return true
                } else {
                    return false
                }
            case .phone:
                if case .phone = field {
                    return true
                } else {
                    return false
                }
            case .email:
                if case .email = field {
                    return true
                } else {
                    return false
                }
            case .internalPassport:
                if case .internalPassport = field {
                    return true
                } else {
                    return false
                }
            case .passportRegistration:
                if case .passportRegistration = field {
                    return true
                } else {
                    return false
                }
            case .temporaryRegistration:
                if case .temporaryRegistration = field {
                    return true
                } else {
                    return false
                }
            }
        })
        if let index = index {
            return values[index]
        } else {
            return nil
        }
    }
    

}

public extension SecureIdValue {
    func isSame(of value: SecureIdValue) -> Bool {
        switch self {
        case .address:
            if case .address = value {
                return true
            } else {
                return false
            }
        case .bankStatement:
            if case .bankStatement = value {
                return true
            } else {
                return false
            }
        case .driversLicense:
            if case .driversLicense = value {
                return true
            } else {
                return false
            }
        case .idCard:
            if case .idCard = value {
                return true
            } else {
                return false
            }
        case .passport:
            if case .passport = value {
                return true
            } else {
                return false
            }
        case .personalDetails:
            if case .personalDetails = value {
                return true
            } else {
                return false
            }
        case .rentalAgreement:
            if case .rentalAgreement = value {
                return true
            } else {
                return false
            }
        case .utilityBill:
            if case .utilityBill = value {
                return true
            } else {
                return false
            }
        case .phone:
            if case .phone = value {
                return true
            } else {
                return false
            }
        case .email:
            if case .email = value {
                return true
            } else {
                return false
            }
        case .internalPassport(_):
            if case .internalPassport = value {
                return true
            } else {
                return false
            }
        case .passportRegistration(_):
            if case .passportRegistration = value {
                return true
            } else {
                return false
            }
        case .temporaryRegistration(_):
            if case .temporaryRegistration = value {
                return true
            } else {
                return false
            }
        }
    }
    func isSame(of value: SecureIdValueKey) -> Bool {
        return self.key == value
    }
    
    
    
    
    var addressValue: SecureIdAddressValue? {
        switch self {
        case let .address(value):
            return value
        default:
            return nil
        }
    }
    
    var identifier: String? {
        switch self {
        case let .passport(value):
            return value.identifier
        case let .driversLicense(value):
            return value.identifier
        case let .idCard(value):
            return value.identifier
        case let .internalPassport(value):
            return value.identifier
        default:
            return nil
        }
    }
    
    var personalDetails: SecureIdPersonalDetailsValue? {
        switch self {
        case let .personalDetails(value):
            return value
        default:
            return nil
        }
    }
    
    var selfieVerificationDocument: SecureIdVerificationDocumentReference? {
        switch self {
        case let .idCard(value):
            return value.selfieDocument
        case let .passport(value):
            return value.selfieDocument
        case let .driversLicense(value):
            return value.selfieDocument
        case let .internalPassport(value):
            return value.selfieDocument
        default:
            return nil
        }
    }
    
    var verificationDocuments: [SecureIdVerificationDocumentReference]? {
        switch self {
        case let .bankStatement(value):
            return value.verificationDocuments
        case let .rentalAgreement(value):
            return value.verificationDocuments
        case let .utilityBill(value):
            return value.verificationDocuments
        case let .passportRegistration(value):
            return value.verificationDocuments
        case let .temporaryRegistration(value):
            return value.verificationDocuments
        default:
            return nil
        }
    }
    
    var translations: [SecureIdVerificationDocumentReference]? {
        switch self {
        case let .passport(value):
            return value.translations
        case let .idCard(value):
            return value.translations
        case let .driversLicense(value):
            return value.translations
        case let .internalPassport(value):
            return value.translations
        case let .utilityBill(value):
            return value.translations
        case let .rentalAgreement(value):
            return value.translations
        case let .temporaryRegistration(value):
            return value.translations
        case let .passportRegistration(value):
            return value.translations
        case let .bankStatement(value):
            return value.translations
        default:
            return nil
        }
    }
    
    var frontSideVerificationDocument: SecureIdVerificationDocumentReference? {
        switch self {
        case let .idCard(value):
            return value.frontSideDocument
        case let .passport(value):
            return value.frontSideDocument
        case let .driversLicense(value):
            return value.frontSideDocument
        case let .internalPassport(value):
            return value.frontSideDocument
        default:
            return nil
        }
    }
    
    var backSideVerificationDocument: SecureIdVerificationDocumentReference? {
        switch self {
        case let .idCard(value):
            return value.backSideDocument
        case let .driversLicense(value):
            return value.backSideDocument
        default:
            return nil
        }
    }
    
    var hasBacksideDocument: Bool {
        switch self {
        case .idCard:
            return true
        case .driversLicense:
            return true
        default:
            return false
        }
    }
    
    var emailValue: SecureIdEmailValue? {
        switch self {
        case let .email(value):
            return value
        default:
            return nil
        }
    }
    
    var requestFieldType: SecureIdRequestedFormFieldValue {
        return key.requestFieldType
    }
    
    var expiryDate: SecureIdDate? {
        switch self {
        case let .idCard(value):
            return value.expiryDate
        case let .passport(value):
            return value.expiryDate
        case let .driversLicense(value):
            return value.expiryDate
        default:
            return nil
        }
    }
}

public extension SecureIdValueKey {
    var requestFieldType: SecureIdRequestedFormFieldValue {
        switch self {
        case .address:
            return .address
        case .bankStatement:
            return .bankStatement(translation: true)
        case .driversLicense:
            return .driversLicense(selfie: true, translation: true)
        case .email:
            return .email
        case .idCard:
            return .idCard(selfie: true, translation: true)
        case .internalPassport:
            return .internalPassport(selfie: true, translation: true)
        case .passport:
            return .passport(selfie: true, translation: true)
        case .passportRegistration:
            return .passportRegistration(translation: true)
        case .personalDetails:
            return .personalDetails(nativeName: true)
        case .phone:
            return .phone
        case .rentalAgreement:
            return .rentalAgreement(translation: true)
        case .temporaryRegistration:
            return .temporaryRegistration(translation: true)
        case .utilityBill:
            return .utilityBill(translation: true)
        }
    }
}

public extension SecureIdRequestedFormFieldValue {
    var rawValue: String {
        switch self {
        case .email:
            return L.secureId.requestPermissionEmail
        case .phone:
            return L.secureId.requestPermissionPhone
        case .address:
            return L.secureId.requestPermissionResidentialAddress
        case .utilityBill:
            return L.secureId.requestPermissionUtilityBill
        case .bankStatement:
            return L.secureId.requestPermissionBankStatement
        case .rentalAgreement:
            return L.secureId.requestPermissionTenancyAgreement
        case .passport:
            return L.secureId.requestPermissionPassport
        case .idCard:
            return L.secureId.requestPermissionIDCard
        case .driversLicense:
            return L.secureId.requestPermissionDriversLicense
        case .personalDetails:
            return L.secureId.requestPermissionPersonalDetails
        case .internalPassport:
            return L.secureId.requestPermissionInternalPassport
        case .passportRegistration:
            return L.secureId.requestPermissionPassportRegistration
        case .temporaryRegistration:
            return L.secureId.requestPermissionTemporaryRegistration
        }
    }
    
    var uploadFrontTitleText: String {
        switch self {
        case .idCard:
            return L.secureId.uploadFront
        case .driversLicense:
            return L.secureId.uploadFront
        default:
            return L.secureId.uploadMain
        }
    }
    var uploadBackTitleText: String {
        switch self {
        case .idCard:
            return L.secureId.uploadReverse
        case .driversLicense:
            return L.secureId.uploadReverse
        default:
            return L.secureId.uploadMain
        }
    }
    
    var hasBacksideDocument: Bool {
        switch self {
        case .idCard:
            return true
        case .driversLicense:
            return true
        default:
            return false
        }
    }
    
    var hasSelfie: Bool {
        switch self {
        case let .passport(selfie, _), let .idCard(selfie, _), let .driversLicense(selfie, _), let .internalPassport(selfie, _):
            return selfie
        default:
            return false
        }
    }
    
    var hasTranslation: Bool {
        switch self {
        case let .passport(_, translation), let .idCard(_, translation), let .driversLicense(_, translation), let .internalPassport(_, translation):
            return translation
        case let .utilityBill(translation), let .rentalAgreement(translation), let .bankStatement(translation), let .passportRegistration(translation), let .temporaryRegistration(translation):
            return translation
        default:
            return false
        }
    }
    
    var emptyDescription: String {
        switch self {
        case .email:
            return L.secureId.requestPermissionEmailEmpty
        case .phone:
            return L.secureId.requestPermissionPhoneEmpty
        case .utilityBill:
            return L.secureId.emptyDescriptionUtilityBill
        case .bankStatement:
            return L.secureId.emptyDescriptionBankStatement
        case .rentalAgreement:
            return L.secureId.emptyDescriptionTenancyAgreement
        case .passportRegistration:
            return L.secureId.emptyDescriptionPassportRegistration
        case .temporaryRegistration:
            return L.secureId.emptyDescriptionTemporaryRegistration
        case .passport:
            return L.secureId.emptyDescriptionPassport
        case .driversLicense:
            return L.secureId.emptyDescriptionDriversLicense
        case .idCard:
            return L.secureId.emptyDescriptionIdentityCard
        case .internalPassport:
            return L.secureId.emptyDescriptionInternalPassport
        case .personalDetails:
            return L.secureId.emptyDescriptionPersonalDetails
        case .address:
            return L.secureId.emptyDescriptionAddress
        }
    }
    
    var descAdd: String {
        switch self {
        case .email:
            return ""
        case .phone:
            return ""
        case .address:
            return L.secureId.addResidentialAddress
        case .utilityBill:
            return L.secureId.addUtilityBill
        case .bankStatement:
            return L.secureId.addBankStatement
        case .rentalAgreement:
            return L.secureId.addTenancyAgreement
        case .passport:
            return L.secureId.addPassport
        case .idCard:
            return L.secureId.addID
        case .driversLicense:
            return L.secureId.addDriverLicense
        case .personalDetails:
            return L.secureId.addPersonalDetails
        case .internalPassport:
            return L.secureId.addInternalPassport
        case .passportRegistration:
            return L.secureId.addPassportRegistration
        case .temporaryRegistration:
            return L.secureId.addTemporaryRegistration
        }
    }
    
    var descEdit: String {
        switch self {
        case .email:
            return ""
        case .phone:
            return ""
        case .address:
            return L.secureId.editResidentialAddress
        case .utilityBill:
            return L.secureId.editUtilityBill
        case .bankStatement:
            return L.secureId.editBankStatement
        case .rentalAgreement:
            return L.secureId.editTenancyAgreement
        case .passport:
            return L.secureId.editPassport
        case .idCard:
            return L.secureId.editID
        case .driversLicense:
            return L.secureId.editDriverLicense
        case .personalDetails:
            return L.secureId.editPersonalDetails
        case .internalPassport:
            return L.secureId.editInternalPassport
        case .passportRegistration:
            return L.secureId.editPassportRegistration
        case .temporaryRegistration:
            return L.secureId.editTemporaryRegistration
        }
    }
}

public extension SecureIdRequestedFormFieldValue  {
    var valueKey: SecureIdValueKey {
        switch self {
        case .address:
            return .address
        case .bankStatement:
            return .bankStatement
        case .driversLicense:
            return .driversLicense
        case .email:
            return .email
        case .idCard:
            return .idCard
        case .passport:
            return .passport
        case .personalDetails:
            return .personalDetails
        case .phone:
            return .phone
        case .rentalAgreement:
            return .rentalAgreement
        case .utilityBill:
            return .utilityBill
        case .internalPassport:
            return .internalPassport
        case .passportRegistration:
            return .passportRegistration
        case .temporaryRegistration:
            return .temporaryRegistration
        }
    }
    
    var primary: SecureIdRequestedFormFieldValue {
        if SecureIdRequestedFormField.just(self).isIdentityField {
            return .personalDetails(nativeName: true)
        }
        if SecureIdRequestedFormField.just(self).isAddressField {
            return .address
        }
        return self
    }
    
    func isEqualToMRZ(_ mrz: TGPassportMRZ) -> Bool {
        switch mrz.documentType.lowercased() {
        case "p":
            if case .passport = self {
                return true
            } else {
                return false
            }
        default:
            return false
        }
    }
    
}


public extension SecureIdGender {
    var stringValue: String {
        switch self {
        case .female:
            return L.secureId.genderFemale
        case .male:
            return L.secureId.genderMale
        }
    }
}

public extension SecureIdDate {
    var stringValue: String {
        return "\(day).\(month).\(year)"
    }
}

public struct SecureIdDocumentValue {
    public let document: SecureIdVerificationDocument
    public let stableId: AnyHashable
    public let context: SecureIdAccessContext
    public init(document: SecureIdVerificationDocument, context: SecureIdAccessContext, stableId: AnyHashable) {
        self.document = document
        self.stableId = stableId
        self.context = context
    }
    public var image: TelegramMediaImage {
        return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: document.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
}
