import AppAnalytics
import FoundationUtils
import Cocoa
import InAppSettings
import InlineStickers
import FeatureNavigation
import InputDataUI
import InputView
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PremiumStatusLoomLibrary {
    enum Mode {
        case status(TelegramUser)
        case reaction

        var isStatus: Bool {
            if case .status = self { return true }
            return false
        }

        var name: String { isStatus ? "status" : "reaction" }
        var analytics: String { isStatus ? "premium.emoji_status" : "settings.quick_reaction" }

        var selectedFile: Int64? {
            guard case let .status(peer) = self else { return nil }
            return peer.emojiStatus?.fileId ?? 0
        }
    }

    typealias Selection = (TelegramMediaFile, StarGift.UniqueGift?, Int32?, CGRect?) -> Void

    static func make(
        context: any AccountContextProtocol,
        mode: Mode,
        onPick: @escaping Selection
    ) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumStatus])
        let session = Session(context: context, mode: mode)
        var boundResult = false

        libraries.implementSource("premiumStatus.catalog") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.analyticsScreen = AnalyticsScreen(rawValue: mode.analytics)
                if !boundResult {
                    boundResult = true
                    let existing = screen.onResult
                    screen.onResult = { result in
                        if let pending = session.pending, result == .string(pending.token) {
                            session.pending = nil
                            onPick(pending.item.file, pending.item.gift, pending.timeout, pending.rect)
                        }
                        existing?(result)
                    }
                }
            }
            let subscription = (session.loadCatalog() |> deliverOnMainQueue).start(next: { catalog in
                if let view = call.origin as? NSView, let files = LoomStickerFiles.owner(of: view) {
                    for item in catalog.files.values {
                        files.register(item.file)
                    }
                }
                session.publish(catalog)
                update(catalog.value)
            })
            return { subscription.dispose() }
        }
        libraries.implementSource("premiumStatus.search") { args, _, update in
            let query = args[0].text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
            let category = args[1].text
            guard !query.isEmpty || !category.isEmpty else {
                update(Self.searchValue(loading: false, items: []))
                return {}
            }
            update(Self.searchValue(loading: true, items: []))
            let catalogs = session.catalog.get() |> deliverOn(prepareQueue)
            let results: Signal<[(String, Item)], NoError>
            if !category.isEmpty {
                results = catalogs |> map { catalog in
                    catalog.matches(catalog.categories.first(where: { $0.id == category })?.identifiers ?? [])
                }
            } else {
                let keywords = (AppActions.perform(.entertainmentInputSource, context)?.searchEmoji(
                    postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext,
                    query: query, completeMatch: false, checkPrediction: false
                ) ?? .single([])) |> distinctUntilChanged |> delay(0.15, queue: .mainQueue())
                results = combineLatest(catalogs, keywords) |> map { $0.matches($1) }
            }
            let subscription = (results |> deliverOnMainQueue).start(next: { items in
                update(Self.searchValue(loading: false, items: items.map { $0.1.value(id: $0.0) }))
            })
            return { subscription.dispose() }
        }
        libraries.implement("premiumStatus.duration") { args in
            .string(timeIntervalString(args[0].asInt ?? 0))
        }
        libraries.implementAction("premiumStatus.choose") { args, call in
            let event = args[0].text
            guard session.pending == nil, let item = session.item(args[1].text) else {
                call.send(event, [.null])
                return
            }
            let timeout = args[2].asInt.flatMap { Int32(exactly: $0) }
            if args[2] != .null {
                guard let timeout, mode.isStatus, !item.clear, [3600, 7200, 28800, 86400, 172800].contains(timeout) else {
                    call.send(event, [.null])
                    return
                }
            }
            let rect: CGRect?
            if mode.isStatus, let view = call.origin as? LoomView, let window = view.window,
               let element = view.element(id: args[3].text + ".media") {
                rect = context.window.convertFromScreen(window.convertToScreen(view.convert(view.rect(of: element), to: nil)))
            } else {
                rect = nil
            }
            let token = UUID().uuidString
            session.pending = (token, item, timeout, rect)
            call.send(event, [.string(token)])
        }
        libraries.implementAction("premiumStatus.setQuick") { args, _ in
            guard !mode.isStatus, let item = session.item(args[0].text) else { return }
            if let emoji = item.file.stickerText {
                AppActions.perform(.entertainmentUpdateQuickReaction, context, .builtin(emoji))
            } else {
                AppActions.perform(.entertainmentUpdateQuickReaction, context, .custom(item.file.fileId.id))
            }
        }
        libraries.implementAction("premiumStatus.copy") { args, _ in
            guard !mode.isStatus, let item = session.item(args[0].text) else { return }
            let text = item.file.stickerText ?? item.file.customEmojiText ?? ""
            let range = 0..<text.length
            let attributes: [ChatTextInputAttribute] = item.custom ? [.animated(range, text, item.file.fileId.id, item.file, item.pack)] : []
            copyToClipboard(ChatTextInputState(inputText: text, selectionRange: range, attributes: attributes))
        }
        libraries.implementAction("premiumStatus.clearRecent") { _, _ in
            guard !mode.isStatus else { return }
            _ = context.engine.stickers.clearRecentlyUsedReactions().start()
        }
        libraries.implementAction("premiumStatus.install") { args, _ in
            session.install(args[0].text)
        }
        libraries.implementAction("premiumStatus.removePack") { args, _ in
            guard let id = session.pack(args[0].text)?.info.id else { return }
            _ = context.engine.stickers.removeStickerPackInteractively(id: id, option: .delete).start()
        }
        libraries.implementAction("premiumStatus.movePack") { args, _ in
            session.movePack(from: args[0].text, to: args[1].text)
        }
        libraries.implementAction("premiumStatus.openPremium") { args, _ in
            if args[0].text == "pack" {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .premiumEmoji, false, nil, nil))
            }
        }
        libraries.implementAction("premiumStatus.applyFocus") { args, _ in
            #if DEBUG
            guard #available(macOS 13, *), mode.isStatus, let item = session.item(args[0].text), !item.clear else { return }
            _ = updateSomeSettingsInteractively(postbox: context.account.postbox) { current in
                var current = current
                current.focusIntentStatusActive = item.file.fileId.id
                return current
            }.startStandalone()
            #endif
        }

        return libraries
    }

    private static func searchValue(loading: Bool, items: [Value]) -> Value {
        .record(["loading": .bool(loading), "items": .list(items)])
    }

    private struct Item {
        let file: TelegramMediaFile
        var gift: StarGift.UniqueGift?
        var pack: ItemCollectionId?
        var selected = false
        var locked = false
        var clear = false

        var custom: Bool { file.stickerText == nil }
        var media: String { LoomStickerFiles.name(file) + ":inline" }

        func value(id: String) -> Value {
            .record([
                "id": .string(id),
                "media": .string(media),
                "label": (file.customEmojiText ?? file.stickerText).map(Value.string) ?? .null,
                "selected": .bool(selected),
                "locked": .bool(locked),
                "custom": .bool(custom),
                "clear": .bool(clear)
            ])
        }
    }

    private struct Pack {
        let info: StickerPackCollectionInfo
        let items: [StickerPackItem]
        let installed: Bool

        var id: String { "pack.\(info.id.id)" }
        var hasPremium: Bool { items.contains { $0.file.isPremiumEmoji } }
    }

    private struct Category {
        let id: String
        let title: String
        let identifiers: [String]

        var value: Value {
            .record(["id": .string(id), "title": .string(title), "emoji": .string(identifiers.first ?? "")])
        }
    }

    private final class Catalog {
        var files: [String: Item] = [:]
        var searchable: [(String, [String])] = []
        var packs: [Pack] = []
        var categories: [Category] = []
        var selected: Int64?
        var premium = false
        var recentTab = false
        var sections: [Value] = []

        func add(
            _ id: String,
            items: [Item],
            title: String = "",
            titleKey: String? = nil,
            expiry: Int32? = nil,
            pack: Pack? = nil,
            clearRecent: Bool = false,
            gap: Bool = false
        ) {
            var seen = Set<MediaId>()
            let values = items.compactMap { item -> Value? in
                guard seen.insert(item.file.fileId).inserted else { return nil }
                return addFile(item, section: id, selected: id != "collectibles")
            }
            let locked = pack?.hasPremium == true && !premium
            sections.append(.record([
                "id": .string(id),
                "title": .string(title),
                "titleKey": titleKey.map(Value.string) ?? .null,
                "expiry": expiry.map { .int(Int($0)) } ?? .null,
                "items": .list(values),
                "pack": .bool(pack != nil),
                "installed": .bool(pack?.installed ?? true),
                "locked": .bool(locked),
                "collapsed": .bool(locked || pack?.installed == false),
                "clearRecent": .bool(clearRecent),
                "gap": .bool(gap)
            ]))
        }

        @discardableResult
        func addFile(_ item: Item, section: String, selected: Bool = true) -> Value {
            let id = "\(section):\(item.file.fileId.namespace):\(item.file.fileId.id)"
            var item = item
            item.selected = selected && self.selected == item.file.fileId.id
            files[id] = item
            return item.value(id: id)
        }

        func matches(_ values: [String]) -> [(String, Item)] {
            let index = PanelEmojiSearchIndex(values)
            var seen = Set<MediaId>()
            return searchable.compactMap { id, keys in
                guard var item = files[id], keys.contains(where: index.contains),
                      seen.insert(item.file.fileId).inserted else { return nil }
                item.locked = !premium && item.custom
                item.pack = nil
                return (id, item)
            }
        }

        var value: Value {
            var focusFilter = false
            #if DEBUG
            if #available(macOS 13, *) { focusFilter = true }
            #endif
            return .record([
                "ready": .bool(true),
                "premium": .bool(premium),
                "recentTab": .bool(recentTab),
                "focusFilter": .bool(focusFilter),
                "focusTitle": .string("Apply for Focus Filter"), //TODOLANG
                "focusNotice": .string("This emoji will be used for system Focus Mode"), //TODOLANG
                "sections": .list(sections),
                "packs": .list(packs.map { pack in
                    .record([
                        "id": .string(pack.id),
                        "pack": .bool(true),
                        "title": .string(pack.info.title),
                        "installed": .bool(pack.installed),
                        "media": .string(pack.items.first.map { LoomStickerFiles.name($0.file._parse()) + ":inline" } ?? "")
                    ])
                }),
                "categories": .list(categories.map(\.value))
            ])
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let mode: Mode
        let catalog = Promise<Catalog>()
        var pending: (token: String, item: Item, timeout: Int32?, rect: CGRect?)?
        private var installedRequests = Set<String>()

        init(context: any AccountContextProtocol, mode: Mode) {
            self.context = context
            self.mode = mode
        }

        func item(_ id: String) -> Item? {
            latest?.files[id]
        }

        func pack(_ id: String) -> Pack? {
            latest?.packs.first { $0.id == id }
        }

        private var latest: Catalog?

        func publish(_ catalog: Catalog) {
            latest = catalog
            self.catalog.set(.single(catalog))
        }

        func loadCatalog() -> Signal<Catalog, NoError> {
            let context = self.context
            let mode = self.mode
            let views: Signal<ItemCollectionsView, NoError>
            let defaults: Signal<[TelegramMediaFile], NoError>
            let reactions: Signal<AvailableReactions?, NoError>
            let pause: Signal<ItemCollectionsView, NoError> = .complete() |> delay(1.0, queue: prepareQueue)
            if mode.isStatus {
                let small = AppActions.perform(.entertainmentDiceEmojies, context, .statusSmall) ?? .complete()
                let full = AppActions.perform(.entertainmentDiceEmojies, context, .status) ?? .complete()
                views = (small |> take(1)) |> then(pause) |> then(full)
                defaults = context.engine.stickers.loadedStickerPack(reference: .iconStatusEmoji, forceActualized: false)
                |> map { result in
                    if case let .result(_, items, _) = result { return items.map { $0.file._parse() } }
                    return []
                }
                |> take(1)
                reactions = .single(nil)
            } else {
                let small = AppActions.perform(.entertainmentDiceEmojies, context, .reactionsSmall(500)) ?? .complete()
                let full = AppActions.perform(.entertainmentDiceEmojies, context, .reactions(8000)) ?? .complete()
                views = (small |> take(1)) |> then(pause) |> then(full)
                defaults = .single([])
                reactions = AppActions.perform(.entertainmentReactionsState, context) ?? .single(nil)
            }
            let featured = Signal<[FeaturedStickerPackItem], NoError>.single([])
                |> then((.complete() |> delay(1.0, queue: prepareQueue)) |> then(context.account.viewTracker.featuredEmojiPacks()))
            let categories = context.engine.stickers.emojiSearchCategories(kind: mode.isStatus ? .status : .emoji)
            let peer = getPeerView(peerId: context.peerId, postbox: context.account.postbox)
            return combineLatest(queue: prepareQueue, views, defaults, reactions, featured, categories, peer)
            |> map { view, defaults, reactions, featured, categories, peer in
                let packs = Self.packs(view, featured: featured)
                let lists = EmojiPanelOrderedLists(view.orderedItemListsViews)
                let catalog = Catalog()
                catalog.packs = packs
                catalog.selected = mode.selectedFile
                catalog.premium = peer?.isPremium ?? context.isPremium
                catalog.categories = (categories?.groups ?? []).enumerated().map { index, group in
                    Category(id: String(index), title: group.title, identifiers: group.identifiers)
                }

                let gifts = lists.uniqueStarGifts.map(\.starGift)
                var giftByFile: [MediaId: StarGift.UniqueGift] = [:]
                for gift in gifts {
                    if let id = gift.file?.fileId, giftByFile[id] == nil { giftByFile[id] = gift }
                }

                if mode.isStatus {
                    catalog.recentTab = !lists.recentStatus.isEmpty || !lists.featuredStatus.isEmpty
                    let now = context.timestamp
                    let expiration = peer?.emojiStatus?.expirationDate ?? now
                    let expiry = expiration > now ? expiration - now : 0
                    let clear = TelegramMediaFile(
                        fileId: .init(namespace: 0, id: 0), partialReference: nil,
                        resource: LocalBundleResource(name: "Icon_Premium_StickerPack", ext: "", color: theme.colors.accent),
                        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                        mimeType: "bundle/jpeg", size: nil, attributes: [], alternativeRepresentations: []
                    )
                    let recent = lists.recentStatus.map { $0.media._parse() }.filter { !isDefaultStatusesPackId($0.emojiReference) }
                    let items = [Item(file: clear, clear: true)] + (Array(defaults.prefix(7)) + recent + lists.featuredStatus.map { $0.media._parse() })
                        .prefix(103).map { Item(file: $0, gift: giftByFile[$0.fileId]) }
                    catalog.add("recent", items: items, expiry: expiry)
                } else {
                    catalog.recentTab = !lists.recentReactions.isEmpty || !lists.topReactions.isEmpty
                    let (top, recent) = Self.reactionItems(lists, reactions: reactions, premium: catalog.premium)
                    catalog.add("recent", items: top)
                    if !recent.isEmpty {
                        let hasCustom = recent.contains(where: \.custom)
                        catalog.add("recentlyUsed", items: recent, titleKey: hasCustom ? "Reactions.RecentlyUsed" : "Reactions.Popular", clearRecent: hasCustom)
                    }
                }

                let collectibleItems = gifts.compactMap { gift in
                    gift.file.map { Item(file: $0, gift: gift) }
                }
                if !collectibleItems.isEmpty {
                    catalog.add("collectibles", items: collectibleItems, titleKey: "Emoji.Collectibles", gap: true)
                }
                for (index, pack) in packs.enumerated() {
                    let items = pack.items.map { item -> Item in
                        let file = item.file._parse()
                        return Item(file: file, gift: giftByFile[file.fileId], pack: pack.info.id)
                    }
                    catalog.add(pack.id, items: items, title: pack.info.title, pack: pack, gap: index > 0)
                    for item in pack.items {
                        let fileId = item.file.fileId
                        let id = "\(pack.id):\(fileId.namespace):\(fileId.id)"
                        catalog.searchable.append((id, item.getStringRepresentationsOfIndexKeys()))
                    }
                }
                let statusSearch = defaults + (lists.recentStatus + lists.featuredStatus + lists.featuredBackgroundIcon + lists.featuredChannelStatus)
                    .map { $0.media._parse() }
                for file in statusSearch {
                    let id = "statusSearch:\(file.fileId.namespace):\(file.fileId.id)"
                    catalog.addFile(Item(file: file, gift: giftByFile[file.fileId]), section: "statusSearch")
                    catalog.searchable.append((id, [file.customEmojiText ?? file.stickerText ?? ""]))
                }
                return catalog
            }
            |> deliverOnMainQueue
        }

        private static func packs(_ view: ItemCollectionsView, featured: [FeaturedStickerPackItem]) -> [Pack] {
            var itemsByPack: [ItemCollectionId: [StickerPackItem]] = [:]
            for entry in view.entries {
                if let item = entry.item as? StickerPackItem {
                    itemsByPack[entry.index.collectionId, default: []].append(item)
                }
            }
            var ids = Set<ItemCollectionId>()
            let installed = view.collectionInfos.compactMap { _, collection, _ -> Pack? in
                guard let info = collection as? StickerPackCollectionInfo, let items = itemsByPack[info.id],
                      ids.insert(info.id).inserted else { return nil }
                return Pack(info: info, items: items, installed: true)
            }
            return installed + featured.compactMap { pack in
                guard !pack.topItems.isEmpty, ids.insert(pack.info.id).inserted else { return nil }
                return Pack(info: pack.info._parse(), items: pack.topItems, installed: false)
            }
        }

        private static func reactionItems(_ lists: EmojiPanelOrderedLists, reactions: AvailableReactions?, premium: Bool) -> ([Item], [Item]) {
            func reaction(_ item: RecentReactionItem) -> MessageReaction.Reaction {
                switch item.content {
                case let .builtin(emoji): return .builtin(emoji)
                case let .custom(file): return .custom(file.fileId.id)
                case .stars: return .stars
                }
            }
            let enabled = reactions?.enabled ?? []
            let popular = lists.topReactions.filter { premium || !reaction($0).emojiString.isEmpty }.prefix(16)
            var seen = Set((Array(popular) + lists.recentReactions).map(reaction))
            var recent = lists.recentReactions
            for item in lists.topReactions where !seen.contains(reaction(item)) {
                if case .builtin = item.content {
                    recent.append(item)
                    seen.insert(reaction(item))
                } else if !lists.recentReactions.isEmpty {
                    recent.append(item)
                    seen.insert(reaction(item))
                }
            }
            for entry in enabled where !seen.contains(entry.value) {
                if case let .builtin(emoji) = entry.value {
                    recent.append(.init(.builtin(emoji)))
                    seen.insert(entry.value)
                }
            }
            func transform(_ item: RecentReactionItem) -> Item? {
                switch item.content {
                case let .builtin(emoji):
                    return enabled.first(where: { $0.value.emojiString == emoji }).map { Item(file: $0.selectAnimation._parse()) }
                case let .custom(file):
                    return Item(file: file._parse(), locked: !premium)
                case .stars:
                    return nil
                }
            }
            let top = popular.compactMap(transform)
            let topFiles = Set(top.map { $0.file.fileId })
            return (top, recent.prefix(80).compactMap(transform).filter { !topFiles.contains($0.file.fileId) })
        }

        func install(_ id: String) {
            guard let pack = pack(id), !pack.installed,
                  (!pack.hasPremium || context.isPremium), installedRequests.insert(id).inserted else { return }
            let context = self.context
            let items: Signal<[StickerPackItem], NoError>
            if EntertainmentWindowedPanels.isEnabled {
                let reference = StickerPackReference.id(id: pack.info.id.id, accessHash: pack.info.accessHash)
                items = context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
                |> filter { result in
                    if case .fetching = result { return false }
                    return true
                }
                |> take(1)
                |> map { result in
                    if case let .result(_, items, _) = result, items.count >= pack.items.count { return items }
                    return []
                }
            } else {
                items = .single(pack.items)
            }
            let request = items |> mapToSignal { items -> Signal<AddStickerPackResult, NoError> in
                guard !items.isEmpty else { return .complete() }
                return context.engine.stickers.addStickerPackInteractively(info: pack.info, items: items)
            }
            _ = (request |> deliverOnMainQueue).start(completed: { [weak self] in
                self?.installedRequests.remove(id)
            })
        }

        func movePack(from: String, to: String) {
            guard from != to, let packs = latest?.packs,
                  let source = packs.first(where: { $0.id == from && $0.installed })?.info.id,
                  let target = packs.first(where: { $0.id == to && $0.installed })?.info.id else { return }
            let namespace = Namespaces.ItemCollection.CloudEmojiPacks
            _ = context.account.postbox.transaction { transaction in
                var infos = transaction.getItemCollectionsInfos(namespace: namespace)
                guard let from = infos.firstIndex(where: { $0.0 == source }),
                      let to = infos.firstIndex(where: { $0.0 == target }), from != to else { return }
                let entry = infos.remove(at: from)
                infos.insert(entry, at: to)
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            }.start()
        }
    }
}
