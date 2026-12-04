import InputDataUI

public enum ChangePhoneNumberLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("settings.phone.intro", bundle: .module) { context, _ in
            PhoneNumberIntroLoomLibrary.make(context: context)
        }
    }
}
