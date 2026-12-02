import Foundation
import TelegramCore
import Postbox
import Localization

public extension AddressNameFormatError {
    var description:String {
        switch self {
        case .startsWithUnderscore:
            return L.error.usernameUnderscopeStart
        case .endsWithUnderscore:
            return L.error.usernameUnderscopeEnd
        case .startsWithDigit:
            return L.error.usernameNumberStart
        case .invalidCharacters:
            return L.error.usernameInvalid
        case .tooShort:
            return L.error.usernameMinimumLength
        }
    }
}

public extension AddressNameAvailability {

    enum Target {
        case username
        case channel
    }
    
    func description(for username: String, target: Target) -> String {
        switch self {
        case .available:
            return L.usernameSettings.available(username)
        case .invalid:
            return L.error.usernameInvalid
        case .taken:
            return L.error.usernameAlreadyTaken
        case .purchaseAvailable:
            switch target {
            case .username:
                return L.username.usernamePurchaseAvailable
            case .channel:
                return L.channel.usernameUsernamePurchaseAvailable
            }
        }
    }
}
