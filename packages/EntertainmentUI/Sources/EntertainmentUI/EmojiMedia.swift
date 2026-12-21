import AppAnalytics
import QuartzCore
import FoundationUtils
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

public final class EmojiMedia {
    public typealias Entry = (TelegramMediaFile, Bool, Bool)
    public typealias Groups = ([Entry], [Entry], Bool, [(TelegramMediaFile, StarGift.UniqueGift)], [TelegramMediaFile])
    typealias Selection = (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void
    private let context: any AccountContextProtocol
    private let selected: Int64?
    private let routing = PanelSearchRouting()
    private var pending: (String, TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?)?
    private weak var screen: LoomScreenController?

    init(_ context: any AccountContextProtocol, selected: Int64?) { self.context = context; self.selected = selected }

    func configuration(_ pick: @escaping Selection) -> LoomScreenConfiguration {
        LoomScreenConfiguration(onResult: { [self] result in
            guard let choice = pending, result == .string(choice.0) else { return }
            pending = nil
            pick(choice.1, choice.2, choice.3, choice.4)
        }, configure: { [self] presentable in
            guard let controller = presentable as? LoomScreenController else { return }
            screen = controller
            controller.analyticsScreen = AnalyticsScreen(rawValue: selected == nil ? "settings.quick_reaction" : "premium.emoji_status")
            _ = controller.hostObject("emojiMedia") { self }
        })
    }

    public var inputs: (Int64?, () -> Bool, () -> Int32, Bool, Queue, Signal<ItemCollectionsView, NoError>, Signal<AvailableReactions?, NoError>,
                        Double, EmojiSearchCategories.Kind?, (EmojiesLoomSession.Lists, [TelegramMediaFile], AvailableReactions?, Bool) -> Groups) {
        let status = selected != nil, context = context
        let loading = PanelViewportPlanner().premiumCatalogLoading(status: status)
        let pause: Signal<ItemCollectionsView, NoError> = .complete() |> delay(loading.upgradeDelay, queue: prepareQueue)
        let small = AppActions.perform(.entertainmentDiceEmojies, context, status ? .statusSmall : .reactionsSmall(loading.previewLimit ?? 0)) ?? .complete()
        let full = AppActions.perform(.entertainmentDiceEmojies, context, status ? .status : .reactions(loading.fullLimit)) ?? .complete()
        let reactions = status ? .single(nil) : (context.reactions.stateValue)
        return (selected, { context.isPremium }, { context.timestamp }, EntertainmentWindowedPanels.isEnabled, prepareQueue,
                small |> take(1) |> then(pause) |> then(full), reactions, loading.featuredDelay,
                routing.categories(picker: "premium", mode: status ? "status" : "reaction"), groups)
    }

    public var actions: ((String, String) -> Double?, ([String], [(String, [String]?, TelegramMediaFile)]) -> [Int],
                         ([TelegramMediaFile]) -> Void, (LoomCall, TelegramMediaFile, StarGift.UniqueGift?, Int32?, String) -> String?,
                         (TelegramMediaFile, ItemCollectionId?, String, Bool) -> Void) {
        (keywordDelay, Self.matches, { [weak screen] files in
            guard let store = screen?.stickerFiles else { return }
            for file in files { store.register(file) }
        }, choose, Self.copy)
    }

    private func groups(_ lists: EmojiesLoomSession.Lists, _ defaults: [TelegramMediaFile], _ reactions: AvailableReactions?, _ premium: Bool) -> Groups {
        let gifts = lists.gifts.compactMap { item in item.starGift.file.map { ($0, item.starGift) } }
        var sources = lists.media.mapValues { items in items.map { $0.media._parse() } }
        sources["defaults"] = defaults
        let search = PanelEmojiSearch.statusSearchSources().flatMap { sources[$0] ?? [] }
        if selected != nil {
            let plan = PanelEmojiCatalog.statusItems(defaults: defaults, recent: lists.media["recentStatus"] ?? [], featured: lists.media["featuredStatus"] ?? [], mode: "premiumStatus")
            let items = plan.entries.map { entry -> Entry in
                switch entry {
                case let .clear(icon): return (PanelEmojiCatalog.clearStatusFile(icon: icon, color: theme.colors.accent), false, true)
                case let .file(file): return (file, false, false)
                }
            }
            return (items, [], plan.recentTab, gifts, search)
        }
        let plan = PanelEmojiCatalog.reactionBuckets(top: lists.reactions["topReactions"] ?? [], recent: lists.reactions["recentReactions"] ?? [], available: reactions, mode: "premiumReaction", premium: premium)
        func entry(_ item: PanelReactionFile) -> Entry { (item.file, item.isCustom, false) }
        return (plan.popular.map(entry), plan.recent.map(entry), plan.recentTab, gifts, search)
    }

    private func keywordDelay(_ query: String, _ category: String) -> Double? {
        let request = routing.premium(query: query, category: category)
        return request.lane == .keyword ? request.delay : nil
    }

    private static func matches(_ keys: [String], _ items: [(String, [String]?, TelegramMediaFile)]) -> [Int] {
        guard let planner = PanelEmojiSearch(keys) else { return [] }
        let indices = planner.matchingIndices(in: items) { item in
            (item.1.map(PanelSearchKeys.index) ?? .label(custom: item.2.customEmojiText, sticker: item.2.stickerText), false)
        }
        let ids = indices.map { items[$0].2.fileId }.map { "\($0.namespace):\($0.id)" }
        return planner.uniqueIndices(ids).map { indices[$0] }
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
