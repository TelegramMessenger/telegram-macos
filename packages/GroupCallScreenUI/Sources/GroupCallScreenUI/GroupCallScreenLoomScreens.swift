import InputDataUI

public enum GroupCallScreenLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("calls.rtmpstart", bundle: .module)
    }
}
