import Foundation
import AppAnalytics
import FoundationUtils
import InlineStickerLayer
import InputDataUI
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class EmojiMedia: LoomBoundLibrary {
    typealias Selection = (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void
    private let context: any AccountContextProtocol
    private let selected: Int64?
    private var pending: (String, TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?)?
    private weak var screen: LoomScreenController?

    private let pick: Selection

    public init?(_ arguments: LoomScreenArguments) {
        let peer: TelegramUser? = arguments.native("peer"), reaction: ((TelegramMediaFile) -> Void)? = arguments.native("reactionCallback")
        guard let context = arguments.context, peer != nil || arguments.state["mode"] == "reaction",
              let pick: Selection = arguments.native("callback") ?? reaction.map({ react in { file, _, _, _ in react(file) } }) else { return nil }
        (self.context, self.selected, self.pick) = (context, peer.map { $0.emojiStatus?.fileId ?? 0 }, pick)
    }

    public func attach(_ screen: LoomScreenController) {
        self.screen = screen
        screen.analyticsScreen = AnalyticsScreen(rawValue: selected == nil ? "settings.quick_reaction" : "premium.emoji_status")
    }

    public func finish(_ result: Value) {
        guard let choice = pending, result == .string(choice.0) else { return }
        pending = nil
        pick(choice.1, choice.2, choice.3, choice.4)
    }

    public var inputs: (Int64?, () -> Bool, () -> Int32, Queue, Signal<ItemCollectionsView, NoError>, Signal<AvailableReactions?, NoError>,
                        Double, EmojiSearchCategories.Kind, () -> TelegramMediaFile, (TelegramMediaFile) -> Bool) {
        let status = selected != nil, context = context
        let loading = PanelCatalogLoading().premium(status: status)
        let pause: Signal<ItemCollectionsView, NoError> = .complete() |> delay(loading.upgradeDelay, queue: prepareQueue)
        let small = AppActions.perform(.entertainmentDiceEmojies, context, status ? .statusSmall : .reactionsSmall(loading.previewLimit ?? 0)) ?? .complete()
        let full = AppActions.perform(.entertainmentDiceEmojies, context, status ? .status : .reactions(loading.fullLimit)) ?? .complete()
        let reactions = status ? .single(nil) : (context.reactions.stateValue)
        return (selected, { context.isPremium }, { context.timestamp }, prepareQueue,
                small |> take(1) |> then(pause) |> then(full), reactions, loading.featuredDelay, status ? .status : .emoji,
                { PanelStatusClear.file(icon: "Icon_Premium_StickerPack", tint: nil) }, { isDefaultStatusesPackId($0.emojiReference) })
    }

    public var actions: (([TelegramMediaFile]) -> Void, (LoomCall, TelegramMediaFile, StarGift.UniqueGift?, Int32?, String) -> String?,
                         (TelegramMediaFile, ItemCollectionId?, String, Bool) -> Void) {
        ({ [weak screen] files in
            guard let store = screen?.stickerFiles else { return }
            for file in files { store.register(file) }
        }, choose, Self.copy)
    }

    private func choose(_ call: LoomCall, _ file: TelegramMediaFile, _ gift: StarGift.UniqueGift?, _ timeout: Int32?, _ tile: String) -> String? {
        guard pending == nil else { return nil }
        var rect: CGRect?
        if selected != nil, let view = call.origin as? LoomView, let window = view.window, let element = view.element(id: tile + ".media") {
            rect = context.window.convertFromScreen(window.convertToScreen(view.convert(view.rect(of: element), to: nil)))
        }
        let token = UUID().uuidString
        pending = (token, file, gift, timeout, rect)
        return token
    }

    private static func copy(_ file: TelegramMediaFile, _ pack: ItemCollectionId?, _ text: String, _ animated: Bool) {
        let range = 0..<text.length
        let attributes: [ChatTextInputAttribute] = animated ? [.animated(range, text, file.fileId.id, file, pack)] : []
        copyToClipboard(ChatTextInputState(inputText: text, selectionRange: range, attributes: attributes))
    }
}
