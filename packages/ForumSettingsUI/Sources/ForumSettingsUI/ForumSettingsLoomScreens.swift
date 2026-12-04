import InputDataUI
import LoomCore
import Postbox

public enum ForumSettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("forum.settings", bundle: .module) { context, arguments in
            guard let peerId = arguments.native("peerId", as: PeerId.self)
                ?? arguments.state["peerId"]?.asInt.map({ PeerId(Int64($0)) })
                ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map({ PeerId($0) }) else {
                return nil
            }
            return ForumSettingsLoomLibrary.make(context: context, peerId: peerId, upgraded: arguments.native("upgraded", as: ((PeerId) -> Void).self))
        }
    }
}
