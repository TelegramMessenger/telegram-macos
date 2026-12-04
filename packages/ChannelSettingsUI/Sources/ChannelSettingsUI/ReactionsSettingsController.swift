import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import TelegramContext
import InputDataUI
import LoomCore

public enum ReactionSettingsMode: String {
    case group
    case channel
    case quick
}

public func ReactionsSettingsController(context: any AccountContextProtocol, peerId: PeerId, allowedReactions: PeerAllowedReactions?, mode: ReactionSettingsMode) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
        return nil
    }
    let state: [String: Value] = [
        "peer": .int(Int(peerId.toInt64())),
        "mode": .string(mode.rawValue),
        "allowed": ReactionsLoomLibrary.value(allowedReactions),
    ]
    let title = mode == .quick ? environment.context.localize("Reaction.Settings.Quick.Title") : nil
    guard let screen = LoomScreens.make(.bundled(id: "peerinfo.reactions", bundle: .module), environment: environment, account: context, title: title, state: state, libraries: ReactionsLoomLibrary.make(context: context)) as? LoomScreenController else {
        return nil
    }
    screen.images = ReactionsLoomImages(context: context)
    return screen
}
