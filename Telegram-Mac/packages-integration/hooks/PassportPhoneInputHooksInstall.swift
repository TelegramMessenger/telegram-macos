import AuthUI
import PassportUI

extension AuthPhoneInputSession: @retroactive PassportPhoneFields {}

func installPassportPhoneInputHooks() {
    PassportPhoneInputHooks.shared = PassportPhoneInputHooks {
        AuthPhoneInputSession()
    }
}
