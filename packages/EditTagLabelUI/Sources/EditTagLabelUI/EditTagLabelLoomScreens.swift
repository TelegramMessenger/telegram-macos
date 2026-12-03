import InputDataUI

public enum EditTagLabelLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("chat.savedtagname", bundle: .module)
        LoomScreenRegistry.register("chat.member_tag_info", bundle: .module)
    }
}
