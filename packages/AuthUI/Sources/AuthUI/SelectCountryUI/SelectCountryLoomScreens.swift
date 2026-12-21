import InputDataUI

public enum SelectCountryLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("app.country_picker", bundle: .module)
    }
}
