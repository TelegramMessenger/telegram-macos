import InputDataUI

public enum AddTonBalanceLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("ton.add_funds", bundle: .module)
    }
}
