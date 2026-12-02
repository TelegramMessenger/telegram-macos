import InputDataUI
import LoomCore
import Postbox
import TelegramContext
import TelegramCore

public extension AppAction where Input == Void, Output == Bool {
    static var channelSettingsEnableBetaFeatures: Self { .init("channelSettings.enableBetaFeatures") }
}

public enum ChannelSettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("channel.suggestpost", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            return SuggestPostLoomLibrary.make(context: context, peerId: peerId)
        }
        LoomScreenRegistry.register("channel.reactions", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments),
                  let available = arguments.native("availableReactions", as: AvailableReactions.self) else {
                return nil
            }
            return ChannelReactionsLoomLibrary.make(context: context, peerId: peerId, available: available)
        }
        LoomScreenRegistry.register("channel.groupemojipack", bundle: .module) { context, arguments in
            let selected = arguments.native("selected", as: StickerPackCollectionInfo.self)
            let updated = arguments.native("updated", as: ((StickerPackCollectionInfo?) -> Void).self) ?? { _ in }
            return GroupEmojiPackLoomLibrary.make(context: context, selected: selected, updated: updated)
        }
        LoomScreenRegistry.register("channel.groupstickerset", bundle: .module) { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            return GroupStickerSetLoomLibrary.make(context: context, peerId: peerId)
        }
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}
