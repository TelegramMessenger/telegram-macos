import AppAnalytics
import ChatModeTypes
import Cocoa
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore

public struct ChannelReactionsEmojiPicker {
    public let controller: ViewController
    public let setSelectedIds: ([Int64]) -> Void

    public init(controller: ViewController, setSelectedIds: @escaping ([Int64]) -> Void) {
        self.controller = controller
        self.setSelectedIds = setSelectedIds
    }
}

public extension AppAction where Input == Void, Output == Bool {
    static var channelSettingsEnableBetaFeatures: Self { .init("channelSettings.enableBetaFeatures") }
}

public extension AppAction where Input == AnalyticsContext?, Output == Void {
    static var channelSettingsOpenStickersBot: Self { .init("entertainment.openStickersBot") }
}

public extension AppAction where Input == (PeerId, [Int64], (StickerPackItem) -> Void), Output == ChannelReactionsEmojiPicker? {
    static var channelSettingsMakeReactionsEmojiPicker: Self { .init("channelSettings.makeReactionsEmojiPicker") }
}

public extension AppAction where Input == (StickerPackReference, Bool, () -> Void), Output == ModalViewController? {
    static var channelSettingsMakeEmojiPackPreviewModal: Self { .init("channelSettings.makeEmojiPackPreviewModal") }
}

public extension AppAction where Input == PeerId, Output == Void {
    static var channelSettingsPushChatAddition: Self { .init("channelSettings.pushChatAddition") }
}

public extension AppAction where Input == (PeerId, ChatCustomContentsProtocol), Output == ViewController {
    static var channelSettingsMakeCustomChatController: Self { .init("channelSettings.makeCustomChatController") }
}

public extension AppAction where Input == String, Output == Void {
    static var channelSettingsExecuteInAppLink: Self { .init("channelSettings.executeInAppLink") }
}

public extension AppAction where Input == Void, Output == AvailableReactions? {
    static var channelSettingsAvailableReactions: Self { .init("channelSettings.availableReactions") }
}

public extension AppAction where Input == Void, Output == Signal<AvailableReactions?, NoError> {
    static var channelSettingsReactionsState: Self { .init("channelSettings.reactionsState") }
}

public extension AppAction where Input == MessageReaction.Reaction, Output == Void {
    static var channelSettingsUpdateQuickReaction: Self { .init("channelSettings.updateQuickReaction") }
}

public extension AppAction where Input == (NSView, String, Int64, () -> NSAttributedString?, Int?), Output == Bool {
    static var channelSettingsToggleReactionInput: Self { .init("channelSettings.toggleReactionInput") }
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
