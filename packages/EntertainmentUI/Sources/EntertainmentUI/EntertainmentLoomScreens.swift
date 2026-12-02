import InputDataUI
import TelegramCore

public enum EntertainmentLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("premium.status", bundle: .module) { context, arguments in
            let mode: PremiumStatusLoomLibrary.Mode
            if let peer = arguments.native("peer", as: TelegramUser.self) {
                mode = .status(peer)
            } else if arguments.state["mode"]?.asString == "reaction" {
                mode = .reaction
            } else {
                return nil
            }
            let onPick: PremiumStatusLoomLibrary.Selection
            if let callback = arguments.native("callback", as: PremiumStatusLoomLibrary.Selection.self) {
                onPick = callback
            } else if let callback = arguments.native("reactionCallback", as: ((TelegramMediaFile) -> Void).self) {
                onPick = { file, _, _, _ in callback(file) }
            } else {
                return nil
            }
            return PremiumStatusLoomLibrary.make(context: context, mode: mode, onPick: onPick)
        }
    }
}
