import AudioPlayerCore
import InputDataUI

public enum AudioPlayerLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("media.volume", bundle: .module) { _, arguments in
            let player = arguments.native("player", as: (() -> APController?).self) ?? { nil }
            return VolumeLoomLibrary.make(player: player)
        }
    }
}
