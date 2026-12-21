import InputDataUI

public enum VerifyAgeLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("account.verifyage", bundle: .module)
    }
}
