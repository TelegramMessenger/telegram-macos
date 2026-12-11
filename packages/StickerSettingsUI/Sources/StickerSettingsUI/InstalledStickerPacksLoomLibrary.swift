import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public extension AppAction where Input == Void, Output == Void {
    static var stickerSettingsOpenInfiniteReactionsPremium: Self { .init("stickerSettings.openInfiniteReactionsPremium") }
}

public extension AppAction where Input == Void, Output == Signal<AvailableReactions?, NoError> {
    static var stickerSettingsReactionsState: Self { .init("stickerSettings.reactionsState") }
}

public extension AppAction where Input == MessageReaction.Reaction, Output == Void {
    static var stickerSettingsUpdateQuickReaction: Self { .init("stickerSettings.updateQuickReaction") }
}

enum InstalledStickerPacksLoomLibrary {
    struct Snapshot {
        var ready: Bool
        var suggest: EmojiStickerSuggestionMode
        var loop: Bool
        var dynamicOrder: Bool
        var featuredCount: Int
        var featuredUnread: Int32?
        var hasEmoji: Bool
        var quick: ContextReaction?
        var quickLoading: Bool
        var packs: [CustomEmojiLoomLibrary.Pack]
    }

    static func quickMedia(_ reaction: ContextReaction?, files: LoomStickerFiles?) -> String {
        switch reaction {
        case let .builtin(_, staticFile, _, _, _):
            return files.map { $0.register(staticFile) + ":inline" } ?? ""
        case let .custom(_, fileId, _, _):
            return "emoji:\(fileId)"
        case let .stars(file, _):
            return files.map { $0.register(file) + ":inline" } ?? ""
        case nil:
            return ""
        }
    }

    static func record(_ snapshot: Snapshot, files: LoomStickerFiles?) -> Value {
        let suggest: String
        switch snapshot.suggest {
        case .all: suggest = "all"
        case .installed: suggest = "installed"
        case .none: suggest = "none"
        }
        var quickLabel = ""
        if case let .builtin(value, _, _, _, _)? = snapshot.quick, case let .builtin(emoji) = value {
            quickLabel = emoji
        }
        return .record([
            "ready": .bool(snapshot.ready),
            "suggest": .string(suggest),
            "loop": .bool(snapshot.loop),
            "dynamicOrder": .bool(snapshot.dynamicOrder),
            "featuredCount": .int(snapshot.featuredCount),
            "featuredUnread": .int(snapshot.featuredUnread.map { Int($0) } ?? -1),
            "hasEmoji": .bool(snapshot.hasEmoji),
            "quick": .string(quickMedia(snapshot.quick, files: files)),
            "quickLoading": .bool(snapshot.quickLoading),
            "quickLabel": .string(quickLabel),
            "packs": .list(snapshot.packs.map { pack in
                .record([
                    "id": .string(String(pack.info.id.id)),
                    "title": .string(pack.info.title),
                    "shortName": .string(pack.info.shortName),
                    "count": .int(Int(pack.count)),
                    "thumbnail": .string(pack.thumbnail.flatMap { files?.register($0) } ?? ""),
                ])
            }),
        ])
    }

    private static func quickReaction(_ context: any AccountContextProtocol) -> Signal<ContextReaction?, NoError> {
        let settings = context.account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings]) |> map { view -> ReactionSettings in
            view.values[PreferencesKeys.reactionSettings]?.get(ReactionSettings.self) ?? .default
        }
        let reactionsState = AppActions.perform(.stickerSettingsReactionsState, context) ?? .single(nil)
        return combineLatest(settings, reactionsState) |> map { settings, available -> ContextReaction? in
            switch settings.quickReaction {
            case .builtin:
                if let reaction = available?.enabled.first(where: { $0.value == settings.quickReaction }) {
                    return .builtin(value: reaction.value, staticFile: reaction.staticIcon._parse(), selectFile: reaction.selectAnimation._parse(), appearFile: reaction.appearAnimation._parse(), isSelected: false)
                }
            case let .custom(fileId):
                if context.isPremium {
                    return .custom(value: settings.quickReaction, fileId: fileId, nil, isSelected: false)
                } else if let first = available?.enabled.first {
                    return .builtin(value: first.value, staticFile: first.staticIcon._parse(), selectFile: first.selectAnimation._parse(), appearFile: first.appearAnimation._parse(), isSelected: false)
                }
            case .stars:
                break
            }
            return nil
        }
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.installedStickers])
        let postbox = context.account.postbox
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        let packsKey: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let emojiPacksKey: PostboxViewKey = .itemCollectionInfos(namespaces: [Namespaces.ItemCollection.CloudEmojiPacks])
        let featuredKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudFeaturedStickerPacks)
        let stickerSettingsKey = ApplicationSpecificPreferencesKeys.stickerSettings
        let autoplayKey = ApplicationSpecificPreferencesKeys.autoplayMedia
        let preferencesKey: PostboxViewKey = .preferences(keys: Set([stickerSettingsKey, autoplayKey]))

        let archived = Promise<[ArchivedStickerPackItem]?>()
        archived.set(.single(nil) |> then(context.engine.stickers.archivedStickerPacks() |> map(Optional.init)))

        libraries.implementSource("installedStickers.state") { _, call, update in
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let initial = Snapshot(
                ready: false,
                suggest: context.stickerSettings.emojiStickerSuggestionMode,
                loop: context.autoplayMedia.loopAnimatedStickers,
                dynamicOrder: context.stickerSettings.dynamicPackOrder,
                featuredCount: 0,
                featuredUnread: nil,
                hasEmoji: false,
                quick: nil,
                quickLoading: true,
                packs: []
            )
            update(record(initial, files: files))
            let featuredUnread: Signal<Int32?, NoError> = .single(nil) |> then(context.account.viewTracker.featuredStickerPacks() |> map { featured in
                Int32(featured.filter { $0.unread }.count)
            })
            let quick: Signal<(ContextReaction?, Bool), NoError> = .single((nil, true)) |> then(quickReaction(context) |> map { ($0, false) })
            let views = postbox.combinedView(keys: [packsKey, emojiPacksKey, featuredKey, preferencesKey])
            let disposable = (combineLatest(views, featuredUnread, quick) |> deliverOnMainQueue).start(next: { view, featuredUnread, quick in
                var stickerSettings = context.stickerSettings
                var autoplay = context.autoplayMedia
                if let preferences = view.views[preferencesKey] as? PreferencesView {
                    if let value = preferences.values[stickerSettingsKey]?.get(StickerSettings.self) {
                        stickerSettings = value
                    }
                    if let value = preferences.values[autoplayKey]?.get(AutoplayMediaPreferences.self) {
                        autoplay = value
                    }
                }
                let entries = (view.views[packsKey] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
                let packs = entries.compactMap { entry -> CustomEmojiLoomLibrary.Pack? in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    return CustomEmojiLoomLibrary.Pack(info: info, topItem: entry.firstItem as? StickerPackItem, count: info.count == 0 ? entry.count : info.count)
                }
                let snapshot = Snapshot(
                    ready: true,
                    suggest: stickerSettings.emojiStickerSuggestionMode,
                    loop: autoplay.loopAnimatedStickers,
                    dynamicOrder: stickerSettings.dynamicPackOrder,
                    featuredCount: (view.views[featuredKey] as? OrderedItemListView)?.items.count ?? 0,
                    featuredUnread: featuredUnread,
                    hasEmoji: !((view.views[emojiPacksKey] as? ItemCollectionInfosView)?.entriesByNamespace[Namespaces.ItemCollection.CloudEmojiPacks]?.isEmpty ?? true),
                    quick: quick.0,
                    quickLoading: quick.1,
                    packs: packs
                )
                update(record(snapshot, files: files))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("installedStickers.setSuggest") { args, _ in
            let mode: EmojiStickerSuggestionMode
            switch args.first?.text {
            case "all": mode = .all
            case "installed": mode = .installed
            case "none": mode = .none
            default: return
            }
            _ = updateStickerSettingsInteractively(postbox: postbox, { $0.withUpdatedEmojiStickerSuggestionMode(mode) }).start()
        }
        libraries.implementAction("installedStickers.setLoop") { args, _ in
            let value = args.first?.isTruthy ?? false
            _ = updateAutoplayMediaSettingsInteractively(postbox: postbox, { $0.withUpdatedLoopAnimatedStickers(value) }).start()
        }
        libraries.implementAction("installedStickers.toggleDynamicOrder") { _, _ in
            _ = updateStickerSettingsInteractively(postbox: postbox, { $0.withUpdatedDynamicPackOrder(!$0.dynamicPackOrder) }).start()
        }
        libraries.implementAction("installedStickers.openFeatured") { _, call in
            LoomScreens.open("stickers.featured", context: context, presentation: .push, navigation: navigation(call, context))
        }
        libraries.implementAction("installedStickers.openArchived") { _, call in
            let target = navigation(call, context)
            _ = (archived.get() |> take(1) |> deliverOnMainQueue).start(next: { packs in
                let updatedPacks: ([ArchivedStickerPackItem]?) -> Void = { packs in
                    archived.set(.single(packs))
                }
                var native: [String: Any] = ["updatedPacks": updatedPacks]
                if let packs {
                    native["archived"] = packs
                }
                LoomScreens.open("stickers.archived", context: context, native: native, presentation: .push, navigation: target)
            })
        }
        libraries.implementAction("installedStickers.openCustomEmoji") { _, _ in
            LoomScreens.open("stickers.customEmoji", context: context, presentation: .push)
        }
        libraries.implementAction("installedStickers.setupQuickReaction") { args, call in
            guard let view = call.origin as? LoomView, let anchor = view.popoverAnchor(id: args.first?.text ?? ""), anchor.popover == nil else { return }
            let callback: (TelegramMediaFile) -> Void = { file in
                if let bundle = file.stickerText {
                    AppActions.perform(.stickerSettingsUpdateQuickReaction, context, .builtin(bundle))
                } else if context.isPremium {
                    AppActions.perform(.stickerSettingsUpdateQuickReaction, context, .custom(file.fileId.id))
                } else {
                    showModalText(for: context.window, text: L.customReaction.premiumAlert, callback: { _ in
                        AppActions.perform(.stickerSettingsOpenInfiniteReactionsPremium, context)
                    })
                }
            }
            if let controller = LoomScreens.controller(
                "premium.status",
                context: context,
                state: ["mode": .string("reaction")],
                native: ["reactionCallback": callback]
            ) {
                controller.bar = .init(height: 0)
                controller._frameRect = NSMakeRect(0, 0, 350, 300)
                showPopover(for: anchor, with: controller, edge: .maxY, inset: NSMakePoint(-80, -35), static: true, animationMode: .reveal)
            }
        }
        libraries.implementAction("installedStickers.openPack") { args, _ in
            if let preview = AppActions.perform(.stickerSettingsMakeStickerPackPreview, context, (nil, [.stickers(.name(args[0].text))])) ?? nil {
                showModal(with: preview, for: context.window)
            }
        }
        libraries.implementAction("installedStickers.removePack") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            _ = context.engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: namespace, id: id), option: .archive).start()
        }
        libraries.implementAction("installedStickers.movePack") { args, _ in
            guard let id = Int64(args[0].text), let reference = Int64(args[1].text), id != reference else { return }
            let after = args[2].isTruthy
            _ = postbox.transaction { transaction -> Void in
                var infos = transaction.getItemCollectionsInfos(namespace: namespace)
                guard let source = infos.firstIndex(where: { $0.0.id == id }) else { return }
                let info = infos.remove(at: source)
                if let target = infos.firstIndex(where: { $0.0.id == reference }) {
                    infos.insert(info, at: after ? target + 1 : target)
                } else {
                    infos.append(info)
                }
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            }.start()
        }
        return libraries
    }

    private static func navigation(_ call: LoomCall, _ context: any AccountContextProtocol) -> NavigationViewController {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }?.navigationController ?? context.bindings.rootNavigation()
    }
}
