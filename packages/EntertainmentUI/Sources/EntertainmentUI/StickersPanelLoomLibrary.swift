import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import FoundationUtils
import ObjcUtils
import MessageTextUtils
import InlineStickerLayer
import ShortPeerRow
import InputDataUI
import ChatModeTypes
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

public final class StickersPanelChat {
    public private(set) var interactions: EntertainmentInteractions?
    public private(set) weak var chatInteraction: (any ChatInteractionProtocol)?
    public private(set) var peerId = PeerId(0)
    fileprivate var onUpdate: (() -> Void)?

    public init() {}

    public func update(interactions: EntertainmentInteractions, chatInteraction: any ChatInteractionProtocol) {
        self.interactions = interactions
        self.chatInteraction = chatInteraction
        self.peerId = chatInteraction.peerId
        onUpdate?()
    }
}

enum StickersPanelLoomLibrary {
    static let mediaPrefix = "stickerPanel:"
    static let cellSize: CGFloat = 60
    static let lineHeight: CGFloat = 65

    struct Panel {
        let state: [String: Value]
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let images: LoomPeerAvatars
        let analyticsScreen: AnalyticsScreen?
    }

    static func make(context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: StickersPanelChat, bottomInset: CGFloat) -> Panel {
        let libraries = LoomLibraries([LoomTelegramLibraries.stickerPanel])
        let session = Session(context: context, chat: chat, mode: mode)
        let postbox = context.account.postbox

        libraries.implementSource("stickerPanel.packs") { args, _, update in
            guard args.first?.isTruthy == true else { return {} }
            let disposable = (session.packsSignal() |> deliverOnMainQueue).start(next: { [weak session] built in
                guard let session else { return }
                session.adopt(built)
                update(built.value)
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("stickerPanel.featured") { args, _, update in
            guard args.first?.isTruthy == true, mode == .common else {
                update(.record(["show": .bool(false), "unread": .bool(false)]))
                return {}
            }
            let featured = session.featuredPacks
            featured.start(context.account.viewTracker.featuredStickerPacks(), onStage: session.onStage.get(), firstLoadDelay: 1.0, queue: prepareQueue)
            let disposable = (combineLatest(featured.snapshot.get(), featured.hasUnread.get()) |> deliverOnMainQueue).start(next: { snapshot, unread in
                update(.record(["show": .bool(!snapshot.items.isEmpty || !snapshot.isLoaded), "unread": .bool(unread)]))
            })
            return {
                disposable.dispose()
                featured.stop()
            }
        }

        libraries.implementSource("stickerPanel.categories") { _, _, update in
            guard mode != .selectAvatar else {
                update(.list([]))
                return {}
            }
            let signal = context.engine.stickers.emojiSearchCategories(kind: .combinedChatStickers) |> map { categories -> [EmojiSearchCategories.Group] in
                var groups = categories?.groups ?? []
                if mode == .intro, let index = groups.firstIndex(where: { $0.kind == .greeting }) {
                    groups.move(at: index, to: 0)
                }
                return groups
            }
            let disposable = (signal |> deliverOnMainQueue).start(next: { [weak session] groups in
                session?.categories = Dictionary(groups.map { (String($0.id), $0) }, uniquingKeysWith: { lhs, _ in lhs })
                update(.list(groups.map { group in
                    .record([
                        "id": .string(String(group.id)),
                        "title": .string(group.title),
                        "media": .string(mediaPrefix + "g:" + String(group.id)),
                        "premium": .bool(group.kind == .premium),
                        "request": .string(group.kind == .premium ? "premium" : group.identifiers.joined()),
                    ])
                }))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("stickerPanel.chat") { _, _, update in
            session.chatUpdate = { [weak session] in
                guard let session else { return }
                update(session.chatValue())
            }
            session.observeChat()
            update(session.chatValue())
            return { [weak session] in
                session?.chatUpdate = nil
            }
        }

        libraries.implementSource("stickerPanel.released") { _, _, update in
            session.lifecycle.attach(release: { [weak session] in
                session?.release()
                update(.bool(true))
            }, rebuild: { [weak session] in
                update(.bool(false))
                DispatchQueue.main.async { session?.restorePosition() }
            })
            return { [weak session] in session?.lifecycle.invalidate() }
        }

        libraries.implementSource("stickerPanel.topSection") { _, call, update in
            session.view = call.origin as? LoomView
            update(.string(session.topSection()))
            session.scrolled()
            return {}
        }

        libraries.implementAction("stickerPanel.visibility") { args, _ in
            session.visibility(args[0].text)
        }

        libraries.implementAction("stickerPanel.search") { args, call in
            let event = args[0].text
            let generation = args[1]
            session.search(query: args[2].text, category: session.categories[args[3].text], reply: { value in
                call.send(event, [generation, value])
            })
        }

        libraries.implementAction("stickerPanel.cancelSearch") { _, _ in
            session.searchDisposable.set(nil)
        }

        libraries.implement("stickerPanel.rows") { args in
            .list(rows(args[0].asList ?? [], width: CGFloat(args[1].asDouble ?? 350)))
        }

        libraries.implementAction("stickerPanel.scrollTo") { args, call in
            session.view = (call.origin as? LoomView) ?? session.view
            session.scroll(to: args[0].text)
        }

        libraries.implementAction("stickerPanel.scrollToTop") { _, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            session.pinned = nil
            screen.loomView?.setScrollPosition(nil)
            screen.pageScrollToTop(animated: true, completion: { _ in })
        }

        libraries.implementAction("stickerPanel.send") { args, _ in
            let name = args[0].text
            session.actionSource(name)?.resolve { file in
                session.send(file, name: name, silent: args[1].isTruthy, schedule: args[2].isTruthy)
            }
        }

        libraries.implementAction("stickerPanel.premiumPreview") { args, _ in
            let name = args[0].text
            guard let view = session.cellView(name) else { return }
            session.actionSource(name)?.resolve { file in chat.interactions?.showStickerPremium(file, view) }
        }

        libraries.implementAction("stickerPanel.showPack") { args, _ in
            guard let reference = session.packReferences[args[0].text] else { return }
            session.showPack(reference)
        }

        libraries.implementAction("stickerPanel.showFileSet") { args, _ in
            guard let reference = session.file(media: args[0].text)?.stickerReference else { return }
            session.showPack(reference)
        }

        libraries.implementAction("stickerPanel.addPack") { args, call in
            let event = args[0].text
            guard let reference = session.packReferences[args[1].text] else { return }
            let signal = context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false)
                |> filter { result in
                    if case .result = result { return true }
                    return false
                }
                |> take(1)
                |> mapToSignal { result -> Signal<ItemCollectionId, NoError> in
                    guard case let .result(info, items, _) = result else { return .complete() }
                    return context.engine.stickers.addStickerPackInteractively(info: info._parse(), items: items) |> map { _ in info.id }
                }
                |> deliverOnMainQueue
            _ = showModalProgress(signal: signal, for: context.window).start(next: { id in
                call.send(event, [.string(packKey(id))])
            })
        }

        libraries.implementAction("stickerPanel.removePack") { args, _ in
            guard let id = collectionId(args[0].text) else { return }
            _ = showModalProgress(signal: context.engine.stickers.removeStickerPackInteractively(id: id, option: .delete), for: context.window).start()
        }

        libraries.implementAction("stickerPanel.archivePack") { args, _ in
            guard let id = collectionId(args[0].text) else { return }
            let option: RemoveStickerPackOption = id.namespace == Namespaces.ItemCollection.CloudEmojiPacks ? .delete : .archive
            _ = context.engine.stickers.removeStickerPackInteractively(id: id, option: option).start()
        }

        libraries.implementAction("stickerPanel.movePack") { args, _ in
            guard let from = collectionId(args[0].text) else { return }
            movePack(postbox: postbox, from: from, reference: collectionId(args[1].text), after: args[2].isTruthy)
        }

        libraries.implementAction("stickerPanel.clearRecent") { _, _ in
            _ = context.engine.stickers.clearRecentlyUsedStickers().start()
        }

        libraries.implementAction("stickerPanel.removeRecent") { args, _ in
            guard let file = session.file(media: args[0].text) else { return }
            context.engine.stickers.removeRecentlyUsedSticker(fileReference: .recentSticker(media: file))
        }

        libraries.implementAction("stickerPanel.addFavorite") { args, call in
            let event = args[0].text
            let limit = args[2].asInt ?? Int(context.premiumLimits.stickers_faved_limit_default)
            session.actionSource(args[1].text)?.resolve { file in
                _ = (addSavedSticker(postbox: postbox, network: context.account.network, file: file, limit: limit) |> deliverOnMainQueue).start(error: { _ in
                    call.send(event, [.bool(false)])
                }, completed: {
                    call.send(event, [.bool(true)])
                })
            }
        }

        libraries.implementAction("stickerPanel.removeFavorite") { args, _ in
            session.actionSource(args[0].text)?.resolve { file in
                if let id = file.id { _ = removeSavedSticker(postbox: postbox, mediaId: id).start() }
            }
        }

        libraries.implementAction("stickerPanel.favoriteLimitNotice") { _, _ in
            showModalText(for: context.window, text: L.chat.contextFavoriteStickersLimitInfo("\(context.premiumLimits.stickers_faved_limit_premium)"), title: L.chat.contextFavoriteStickersLimitTitle, callback: { _ in
                AppActions.perform(.featureShowPremiumLimit, context, (.faveStickers, nil))
            })
        }

        libraries.implementAction("stickerPanel.createSticker") { _, call in
            guard #available(macOS 14.0, *) else { return }
            let screen = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            let chatInteraction = chat.chatInteraction
            let analyticsContext = chatInteraction.map { Analytics.shared.captureContext(engine: context.engine, peerId: $0.peerId, inherited: screen?.analyticsContext) } ?? Analytics.shared.unresolvedContext()
            presentCreateSticker(context: context, chatInteraction: chatInteraction, analyticsContext: analyticsContext)
        }

        libraries.implementAction("stickerPanel.pinMenu") { args, _ in
            session.pinMenu(args[0].text)
        }

        libraries.implementAction("stickerPanel.drag") { args, call in
            guard let dragItem = chat.interactions?.dragItem,
                  let window = (call.origin as? NSView)?.window else { return }
            let point = window.mouseLocationOutsideOfEventStream
            let ended = args[1].isTruthy
            session.drag(name: args[0].text, ended: ended) { file in
                dragItem(.file(file), nil, ended ? .ended(point) : .moved(point))
            }
        }

        libraries.implementAction("stickerPanel.peek") { _, call in
            guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
            let preview = StickersPanelPressPreview(view: view, file: { [weak session] name in session?.file(media: name) }, cell: { [weak session] name in session?.cellView(name) })
            guard let name = preview.media(at: window.mouseLocationOutsideOfEventStream) else { return }
            session.actionSource(name)?.resolve { _ in
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    startModalPreviewHandle(preview, window: window, context: context)
                }
            }
        }

        let media: LoomNativeControlFactory = { [weak session] element, _ in
            guard let session, element.style.image.hasPrefix(mediaPrefix) else { return nil }
            let name = element.style.image
            guard let source = session.source(media: name) else { return nil }
            let cell = StickersPanelCell(context: context, source: source, tint: name.hasPrefix(mediaPrefix + "t:") ? theme.colors.accent : nil)
            session.track(cell, name: name)
            return cell
        }

        let canCreate: Bool
        if #available(macOS 14.0, *) {
            canCreate = mode == .common
        } else {
            canCreate = false
        }
        let state: [String: Value] = [
            "mode": .string(modeName(mode)),
            "canCreate": .bool(canCreate),
            "bottomInset": .int(Int(bottomInset)),
        ]
        return Panel(state: state, libraries: libraries, media: media, images: session.avatars, analyticsScreen: analyticsScreen(mode))
    }

    static func modeName(_ mode: EntertainmentViewControllerMode) -> String {
        switch mode {
        case .common: return "common"
        case .selectAvatar: return "selectAvatar"
        case .stories: return "stories"
        case .intro: return "intro"
        }
    }

    static func analyticsScreen(_ mode: EntertainmentViewControllerMode) -> AnalyticsScreen? {
        switch mode {
        case .common, .stories: return .chatInputStickers
        case .intro: return .appStickerPicker
        case .selectAvatar: return nil
        }
    }

    static func packKey(_ id: ItemCollectionId) -> String {
        "\(id.namespace)_\(id.id)"
    }

    static func collectionId(_ key: String) -> ItemCollectionId? {
        let parts = key.split(separator: "_")
        guard parts.count == 2, let namespace = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return ItemCollectionId(namespace: namespace, id: id)
    }

    static func perLine(_ width: CGFloat) -> Int {
        let width = max(width, 350)
        var count = 0
        var x: CGFloat = 5
        while x + cellSize < width {
            count += 1
            x += cellSize + 10
        }
        return max(1, count)
    }

    static func headerHeight(_ section: LoomRecord) -> CGFloat {
        switch section["kind"]?.text ?? "" {
        case "saved", "related": return 5
        case "found": return 55
        default: return 35
        }
    }

    static func rows(_ sections: [Value], width: CGFloat) -> [Value] {
        let columns = perLine(width)
        var rows: [Value] = []
        for case let .record(section) in sections {
            let id = section["id"]?.text ?? ""
            let items = section["items"]?.asList ?? []
            let create = section["create"]?.isTruthy == true
            guard !items.isEmpty || create else { continue }
            var head = section
            head["items"] = nil
            rows.append(.record([
                "id": .string("h." + id),
                "kind": .string("header"),
                "height": .double(Double(headerHeight(section))),
                "section": .record(head),
            ]))
            let offset = create ? 1 : 0
            var line = 0
            var start = 0
            while start < items.count + offset {
                let end = min(start + columns, items.count + offset)
                var cells = Array(items[max(0, start - offset) ..< end - offset])
                if create && start == 0 {
                    cells.insert(.record(["id": .string("create." + id), "create": .bool(true)]), at: 0)
                }
                rows.append(.record([
                    "id": .string("l." + id + "." + String(line)),
                    "kind": .string("line"),
                    "height": .double(Double(lineHeight)),
                    "section": .record(head),
                    "cells": .list(cells),
                ]))
                line += 1
                start = end
            }
        }
        return rows
    }

    static func section(ofRow key: String) -> String {
        if key.hasPrefix("h.") {
            return String(key.dropFirst(2))
        }
        if key.hasPrefix("l."), let dot = key.lastIndex(of: ".") {
            return String(key[key.index(key.startIndex, offsetBy: 2) ..< dot])
        }
        return ""
    }

    private static func movePack(postbox: Postbox, from: ItemCollectionId, reference: ItemCollectionId?, after: Bool) {
        _ = postbox.transaction { transaction -> Void in
            var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks)
            guard let index = infos.firstIndex(where: { $0.0 == from }) else { return }
            let moved = infos.remove(at: index)
            if let reference {
                if let target = infos.firstIndex(where: { $0.0 == reference }) {
                    infos.insert(moved, at: after ? target + 1 : target)
                } else {
                    infos.append(moved)
                }
            } else if after {
                infos.append(moved)
            } else {
                infos.insert(moved, at: 0)
            }
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: Namespaces.ItemCollection.CloudStickerPacks, content: .sync, noDelay: false)
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: infos)
        }.start()
    }

    enum Source {
        case file(TelegramMediaFile)
        case emoji(Int64)
        case category(EmojiSearchCategories.Group)
        case loading(Signal<TelegramMediaFile?, NoError>)

        @discardableResult
        func resolve(_ apply: @escaping (TelegramMediaFile) -> Void) -> Disposable? {
            switch self {
            case let .file(file):
                apply(file)
                return nil
            case let .loading(signal):
                return signal.start(next: { file in
                    if let file { apply(file) }
                })
            case .emoji, .category:
                return nil
            }
        }
    }

    struct InstalledPack {
        let entry: ItemCollectionInfoEntry
        let info: StickerPackCollectionInfo
        let items: [Value]
        let initialPage: InstalledStickerPage?
        let positions: [Int64: Int]
        let pages: [InstalledStickerPage]

        func source(id: Int64, window: InstalledStickerWindow) -> Source? {
            guard let index = positions[id] else { return nil }
            let page = pages[index]
            let before = pages[max(0, index - 12)]
            let after = pages[min(pages.count - 1, index + 12)]
            if before !== page { window.prefetch(before) }
            if after !== page && after !== before { window.prefetch(after) }
            return window.source(page, id: id)
        }
    }

    private static func installedPacks(postbox: Postbox, premiumIsBlocked: Bool) -> Signal<[InstalledPack], NoError> {
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        var previous: [ItemCollectionId: InstalledPack] = [:]
        return postbox.combinedView(keys: [key]) |> mapToSignal { view in
            let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
            return postbox.transaction { transaction -> [InstalledPack] in
                var packs: [InstalledPack] = []
                for (position, entry) in entries.enumerated() {
                    if let cached = previous[entry.id], cached.entry === entry {
                        packs.append(cached)
                        continue
                    }
                    guard let info = entry.info as? StickerPackCollectionInfo else { continue }
                    let section = "pack." + packKey(entry.id)
                    let stickers = transaction.getItemCollectionItems(collectionId: entry.id).compactMap { $0 as? StickerPackItem }
                    var regular: [(id: Int64, item: Value, page: InstalledStickerPage)] = []
                    var premium: [(id: Int64, item: Value, page: InstalledStickerPage)] = []
                    var initialPage: InstalledStickerPage?
                    for start in stride(from: 0, to: stickers.count, by: InstalledStickerPage.capacity) {
                        let slice = stickers[start ..< min(start + InstalledStickerPage.capacity, stickers.count)]
                        let eligible = premiumIsBlocked ? slice.filter { !$0.file.isPremiumSticker } : Array(slice)
                        guard !eligible.isEmpty else { continue }
                        let middle = slice[slice.startIndex + slice.count / 2]
                        let center = ItemCollectionViewEntryIndex(collectionIndex: Int32(position), collectionId: entry.id, itemIndex: middle.index)
                        let warm = packs.isEmpty && initialPage == nil
                        let page = InstalledStickerPage(center: center, items: eligible, warm: warm)
                        if warm { initialPage = page }
                        for sticker in eligible {
                            let file = sticker.file
                            let id = file.fileId.id
                            let isPremium = file.isPremiumSticker
                            let record = item(id: id, section: section, dimensions: file.dimensions, premium: isPremium, label: file.stickerDisplayText, hasSet: false)
                            if isPremium { premium.append((id, record, page)) } else { regular.append((id, record, page)) }
                        }
                    }
                    regular.append(contentsOf: premium)
                    let positions = Dictionary(regular.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
                    packs.append(InstalledPack(entry: entry, info: info, items: regular.map(\.item), initialPage: initialPage, positions: positions, pages: regular.map(\.page)))
                }
                previous = Dictionary(uniqueKeysWithValues: packs.map { ($0.entry.id, $0) })
                return packs
            }
        }
    }

    struct Built {
        let value: Value
        let files: [Int64: TelegramMediaFile]
        let installed: [String: InstalledPack]
        let tabs: [String: Source]
        let references: [String: StickerPackReference]
        let peers: [Peer]
        let specific: ItemCollectionId?
    }

    private static func item(_ file: TelegramMediaFile, section: String) -> Value {
        item(id: file.fileId.id, section: section, dimensions: file.dimensions, premium: file.isPremiumSticker, label: file.stickerText, hasSet: file.stickerReference != nil)
    }

    private static func item(id: Int64, section: String, dimensions: PixelDimensions?, premium: Bool, label: String?, hasSet: Bool) -> Value {
        let size = dimensions?.size.aspectFitted(NSMakeSize(cellSize, cellSize)) ?? NSMakeSize(cellSize, cellSize)
        return .record([
            "id": .string(String(id)),
            "media": .string(mediaPrefix + "c:" + section + ":" + String(id)),
            "premium": .bool(premium),
            "w": .double(Double(size.width)),
            "h": .double(Double(size.height)),
            "label": .string(label ?? ""),
            "set": .bool(hasSet),
        ])
    }

    static func sortedPremiumLast(_ files: [TelegramMediaFile]) -> [TelegramMediaFile] {
        files.filter { !$0.isPremiumSticker } + files.filter { $0.isPremiumSticker }
    }

    static func thumbnail(_ info: StickerPackCollectionInfo, topItem: StickerPackItem?) -> Source? {
        if let thumbnail = info.thumbnail {
            let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: info.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: info.immediateThumbnailData, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: thumbnail.typeHint == .video ? "webm-preview" : "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)], alternativeRepresentations: [])
            return .file(file)
        } else if let fileId = info.thumbnailFileId {
            return .emoji(fileId)
        } else if let topItem {
            return .file(topItem.file._parse())
        }
        return nil
    }

    static func build(lists: [OrderedItemListView], installedPacks: [InstalledPack], specific: (PeerSpecificStickerPackData, Peer)?, premiumIsBlocked: Bool, mode: EntertainmentViewControllerMode, canCreate: Bool, favLimit: Int, favPremiumLimit: Int) -> Built {
        var sections: [Value] = []
        var tabs: [Value] = []
        var files: [Int64: TelegramMediaFile] = [:]
        var thumbs: [String: Source] = [:]
        var references: [String: StickerPackReference] = [:]
        var peers: [Peer] = []
        var specificId: ItemCollectionId?
        var seen = Set<MediaId>()
        var createPlaced = !canCreate

        func section(_ id: String, kind: String, title: String, packId: String, installed: Bool, items: [Value]) {
            var create = false
            if !createPlaced, kind == "recent" || kind == "specific" || kind == "pack" {
                create = true
                createPlaced = true
            }
            sections.append(.record([
                "id": .string(id),
                "kind": .string(kind),
                "title": .string(title),
                "packId": .string(packId),
                "installed": .bool(installed),
                "create": .bool(create),
                "items": .list(items),
            ]))
        }

        func records(_ sectionFiles: [TelegramMediaFile], in section: String) -> [Value] {
            for file in sectionFiles { files[file.fileId.id] = file }
            return sortedPremiumLast(sectionFiles).map { item($0, section: section) }
        }

        let savedItems = lists.count > 1 ? lists[1].items : []
        let recentItems = lists.first?.items ?? []
        let savedIds = savedItems.compactMap { $0.contents.get(SavedStickerItem.self)?.file._parse().fileId.id }

        var saved: [TelegramMediaFile] = []
        for entry in savedItems {
            guard let file = entry.contents.get(SavedStickerItem.self)?.file._parse(), let id = file.id, !seen.contains(id) else { continue }
            if !file.isPremiumSticker || !premiumIsBlocked {
                seen.insert(id)
                saved.append(file)
            }
        }
        if !savedItems.isEmpty {
            tabs.append(.record(["id": .string("saved"), "kind": .string("saved"), "label": .string(""), "packId": .string(""), "media": .string("")]))
        }
        if !saved.isEmpty {
            section("saved", kind: "saved", title: "", packId: "", installed: false, items: records(saved, in: "saved"))
        }

        var recent: [TelegramMediaFile] = []
        for entry in recentItems {
            if let file = entry.contents.get(RecentMediaItem.self)?.media._parse(), let id = file.id, !seen.contains(id), file.isStaticSticker || file.isAnimatedSticker {
                if !file.isPremiumSticker || !premiumIsBlocked {
                    seen.insert(id)
                    recent.append(file)
                }
            }
            if recent.count == 20 { break }
        }
        if !recentItems.isEmpty {
            tabs.append(.record(["id": .string("recent"), "kind": .string("recent"), "label": .string(""), "packId": .string(""), "media": .string("")]))
        }
        if !recent.isEmpty {
            section("recent", kind: "recent", title: "", packId: "", installed: false, items: records(recent, in: "recent"))
        }

        if let (data, peer) = specific, let info = data.packInfo {
            let parsed = info.0._parse()
            let key = packKey(parsed.id)
            references[key] = .id(id: parsed.id.id, accessHash: parsed.accessHash)
            peers.append(peer)
            tabs.append(.record(["id": .string("specific"), "kind": .string("specific"), "label": .string(parsed.title.isEmpty ? L.stickers.groupStickers : parsed.title), "packId": .string(key), "media": .string(LoomPeerAvatars.name(peer.id))]))
            var specificFiles: [TelegramMediaFile] = []
            for case let entry as StickerPackItem in info.1 {
                let file = entry.file._parse()
                if let id = file.id, !seen.contains(id), file.isStaticSticker || file.isAnimatedSticker {
                    if !file.isPremiumSticker || !premiumIsBlocked {
                        seen.insert(id)
                        specificFiles.append(file)
                    }
                }
            }
            if !specificFiles.isEmpty {
                specificId = parsed.id
                section("specific", kind: "specific", title: parsed.title, packId: key, installed: false, items: records(specificFiles, in: "specific"))
            }
        }

        var installed: [String: InstalledPack] = [:]
        for pack in installedPacks {
            let info = pack.info
            let key = packKey(info.id)
            let sectionId = "pack." + key
            installed[sectionId] = pack
            references[key] = .id(id: info.id.id, accessHash: info.accessHash)
            thumbs[key] = thumbnail(info, topItem: pack.entry.firstItem as? StickerPackItem)
            tabs.append(.record(["id": .string(sectionId), "kind": .string("pack"), "label": .string(info.title.isEmpty ? L.voiceOver.stickers : info.title), "packId": .string(key), "media": .string(mediaPrefix + "t:" + key)]))
            if !pack.items.isEmpty {
                section(sectionId, kind: "pack", title: info.title.isEmpty ? info.shortName : info.title, packId: key, installed: true, items: pack.items)
            }
        }

        let value: Value = .record([
            "sections": .list(sections),
            "tabs": .list(tabs),
            "savedIds": .list(savedIds.map { .string(String($0)) }),
            "favLimit": .int(favLimit),
            "favPremiumLimit": .int(favPremiumLimit),
        ])
        return Built(value: value, files: files, installed: installed, tabs: thumbs, references: references, peers: peers, specific: specificId)
    }

    struct SearchData {
        let sets: FoundStickerSets
        let loading: Bool
        let related: [FoundStickerItem]
        let premium: [TelegramMediaFile]
    }

    static func buildSearch(_ data: SearchData, mode: EntertainmentViewControllerMode) -> (value: Value, files: [Int64: TelegramMediaFile], references: [String: StickerPackReference], found: [ItemCollectionId]) {
        var sections: [Value] = []
        var files: [Int64: TelegramMediaFile] = [:]
        var references: [String: StickerPackReference] = [:]
        var found: [ItemCollectionId] = []
        guard !data.loading else {
            return (.record(["loading": .bool(true), "sections": .list([])]), files, references, found)
        }
        if !data.related.isEmpty {
            var seen = Set<MediaId>()
            var related: [TelegramMediaFile] = []
            for item in data.related {
                guard let id = item.file.id, seen.insert(id).inserted else { continue }
                related.append(item.file)
            }
            related = related.filter { $0.isAnimatedSticker } + related.filter { !$0.isAnimatedSticker }
            related = sortedPremiumLast(related)
            for file in related { files[file.fileId.id] = file }
            sections.append(.record(["id": .string("related"), "kind": .string("related"), "title": .string(""), "subtitle": .string(""), "packId": .string(""), "installed": .bool(false), "create": .bool(false), "items": .list(related.map { item($0, section: "related") })]))
        }
        if mode == .common {
            var available = data.sets.entries
            var seenSets = Set<ItemCollectionId>()
            for set in data.sets.infos {
                guard !available.isEmpty else { break }
                guard let info = set.1 as? StickerPackCollectionInfo else { continue }
                var setFiles: [TelegramMediaFile] = []
                for (i, entry) in available.enumerated().reversed() where entry.index.collectionId == info.id {
                    if let item = available.remove(at: i).item as? StickerPackItem {
                        setFiles.insert(item.file._parse(), at: 0)
                    }
                }
                guard !setFiles.isEmpty, seenSets.insert(info.id).inserted else { continue }
                let key = packKey(info.id)
                let sectionId = "found." + key
                references[key] = .id(id: info.id.id, accessHash: info.accessHash)
                found.append(info.id)
                let shown = sortedPremiumLast(Array(setFiles.prefix(5)))
                for file in shown { files[file.fileId.id] = file }
                sections.append(.record(["id": .string(sectionId), "kind": .string("found"), "title": .string(info.title.isEmpty ? info.shortName : info.title), "subtitle": .string(L.stickers.count(Int(info.count))), "packId": .string(key), "installed": .bool(set.3), "create": .bool(false), "items": .list(shown.map { item($0, section: sectionId) })]))
            }
            if !data.premium.isEmpty {
                let premium = sortedPremiumLast(data.premium)
                for file in premium { files[file.fileId.id] = file }
                sections.append(.record(["id": .string("premium"), "kind": .string("premium"), "title": .string(""), "subtitle": .string(""), "packId": .string(""), "installed": .bool(false), "create": .bool(false), "items": .list(premium.map { item($0, section: "premium") })]))
            }
        }
        return (.record(["loading": .bool(false), "sections": .list(sections)]), files, references, found)
    }

    private final class WeakView {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }

    fileprivate final class Session {
        let context: any AccountContextProtocol
        let chat: StickersPanelChat
        let mode: EntertainmentViewControllerMode
        let lifecycle = EmojiesDataLifecycle()
        let featuredPacks = PanelFeaturedPacks<FeaturedStickerPackItem>(isUnread: { $0.unread }, id: { AnyHashable($0.info.id) })
        let onStage = ValuePromise<Bool>(true, ignoreRepeated: true)
        let peerId = ValuePromise<PeerId>(PeerId(0), ignoreRepeated: true)
        let searchDisposable = MetaDisposable()
        let avatars: LoomPeerAvatars
        private let preloadDisposable = DisposableSet()
        private var preloaded = Set<ItemCollectionId>()
        weak var view: LoomView? {
            didSet {
                guard view !== oldValue else { return }
                view?.pacesHostedStartsWhileScrolling = true
            }
        }
        var categories: [String: EmojiSearchCategories.Group] = [:]
        var chatUpdate: (() -> Void)?
        var pinned: (section: String, offset: CGFloat)?
        private(set) var files: [Int64: TelegramMediaFile] = [:]
        private(set) var tabSources: [String: Source] = [:]
        private(set) var packReferences: [String: StickerPackReference] = [:]
        private var searchReferences: [String: StickerPackReference] = [:]
        private var searchFiles: [Int64: TelegramMediaFile] = [:]
        private var installed: [String: InstalledPack] = [:]
        private let window: InstalledStickerWindow
        private let menuDisposable = MetaDisposable()
        private var menuSource: (name: String, source: Source)?
        private let dragDisposable = MetaDisposable()
        private var draggedSource: (name: String, source: Source)?
        private var specificPack: ItemCollectionId?
        private var cells: [String: WeakView] = [:]
        private weak var observed: (any ChatInteractionProtocol)?
        private let chatDisposable = MetaDisposable()
        private var applying = 0
        private var savedPosition: LoomView.LoomScrollPosition?
        private var lastTop = ""

        init(context: any AccountContextProtocol, chat: StickersPanelChat, mode: EntertainmentViewControllerMode) {
            self.context = context
            self.chat = chat
            self.mode = mode
            let postbox = context.account.postbox
            self.window = InstalledStickerWindow { $0.load(postbox) }
            self.avatars = LoomPeerAvatars(account: context.account)
            self.peerId.set(chat.peerId)
            chat.onUpdate = { [weak self] in
                guard let self else { return }
                self.peerId.set(self.chat.peerId)
                self.observeChat()
                self.chatUpdate?()
            }
        }

        deinit {
            chatDisposable.dispose()
            searchDisposable.dispose()
            preloadDisposable.dispose()
            dragDisposable.dispose()
            menuDisposable.dispose()
            featuredPacks.stop()
            lifecycle.invalidate()
        }

        func packsSignal() -> Signal<Built, NoError> {
            let context = self.context
            let mode = self.mode
            let canCreate: Bool
            if #available(macOS 14.0, *) {
                canCreate = mode == .common
            } else {
                canCreate = false
            }
            let specific: Signal<(PeerSpecificStickerPackData, Peer)?, NoError> = peerId.get() |> mapToSignal { peerId -> Signal<Peer?, NoError> in
                if peerId.toInt64() == 0 {
                    return .single(nil)
                }
                return context.account.postbox.transaction { $0.getPeer(peerId) }
            } |> mapToSignal { peer -> Signal<(PeerSpecificStickerPackData, Peer)?, NoError> in
                guard let peer, peer.isSupergroup else { return .single(nil) }
                return context.engine.peers.peerSpecificStickerPack(peerId: peer.id) |> map { ($0, peer) }
            }
            let postbox = context.account.postbox
            let keys: [PostboxViewKey] = [Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudSavedStickers].map { .orderedItemList(id: $0) }
            let lists = postbox.combinedView(keys: keys) |> map { view in keys.compactMap { view.views[$0] as? OrderedItemListView } }
            let premiumIsBlocked = context.premiumIsBlocked
            let installed = installedPacks(postbox: postbox, premiumIsBlocked: premiumIsBlocked)
            let favLimit = Int(context.premiumLimits.stickers_faved_limit_default)
            let favPremiumLimit = Int(context.premiumLimits.stickers_faved_limit_premium)
            return combineLatest(queue: prepareQueue, lists, installed, specific) |> map { lists, installed, specific in
                build(lists: lists, installedPacks: installed, specific: specific, premiumIsBlocked: premiumIsBlocked, mode: mode, canCreate: canCreate, favLimit: favLimit, favPremiumLimit: favPremiumLimit)
            }
        }

        func adopt(_ built: Built) {
            installed = built.installed
            for pack in installed.values {
                if let page = pack.initialPage, page.initialFiles != nil {
                    window.prefetch(page)
                }
            }
            files = built.files
            tabSources = built.tabs
            packReferences = built.references.merging(searchReferences, uniquingKeysWith: { lhs, _ in lhs })
            avatars.update(built.peers)
            specificPack = built.specific
            applying += 1
            DispatchQueue.main.async { [weak self] in self?.applying -= 1 }
        }

        func release() {
            savedPosition = view?.scrollPosition().flatMap { position in
                let id = section(ofRow: position.key.text)
                return id == "related" || id == "premium" || id.hasPrefix("found.") ? nil : position
            }
            searchDisposable.set(nil)
            installed.removeAll()
            window.reset()
            menuSource = nil
            menuDisposable.set(nil)
            draggedSource = nil
            dragDisposable.set(nil)
            files.removeAll()
            searchFiles.removeAll()
            tabSources.removeAll()
            cells.removeAll()
            pinned = nil
        }

        func restorePosition() {
            if let position = savedPosition {
                savedPosition = nil
                view?.setScrollPosition(position)
            }
            lifecycle.didApplyTransition()
        }

        func visibility(_ event: String) {
            switch event {
            case "willAppear":
                onStage.set(true)
                lifecycle.willAppear()
            case "willDisappear":
                activity(false)
                onStage.set(false)
                lifecycle.willDisappear()
            case "hostWillAppear":
                lifecycle.hostWillAppear()
            case "hostWillDisappear":
                lifecycle.hostWillDisappear()
            case "prepare":
                let onStage = self.onStage
                lifecycle.prepare(onStage: { onStage.set($0) })
            default:
                break
            }
        }

        func observeChat() {
            guard observed !== chat.chatInteraction else { return }
            chatDisposable.set(nil)
            observed = chat.chatInteraction
            guard let observed else { return }
            let updates = observed.stickerPresentationUpdates
                |> distinctUntilChanged(isEqual: { $0.restriction == $1.restriction && $0.canSchedule == $1.canSchedule })
                |> deliverOnMainQueue
            chatDisposable.set(updates.start(next: { [weak self] _ in self?.chatUpdate?() }))
        }

        func chatValue() -> Value {
            let chatInteraction = chat.chatInteraction
            var restriction = ""
            if let chatInteraction, let peer = chatInteraction.presentationPeer {
                restriction = permissionText(from: peer, for: .banSendStickers, cachedData: chatInteraction.presentationCachedData) ?? ""
            }
            return .record([
                "restriction": .string(restriction),
                "canSchedule": .bool(chatInteraction?.presentationSendPaidMessageStars == nil),
            ])
        }

        private func activity(_ isPresent: Bool) {
            guard let chatInteraction = chat.chatInteraction, chatInteraction.peerId.toInt64() != 0 else { return }
            chatInteraction.interactionContext.account.updateLocalInputActivity(peerId: chatInteraction.activitySpace, activity: .choosingSticker, isPresent: isPresent)
        }

        func scrolled() {
            guard lifecycle.isVisible, applying == 0 else { return }
            activity(true)
        }

        func topSection() -> String {
            guard let view, let scroll = view.firstScroll() else { return lastTop }
            if let pinned {
                if abs(scroll.scrollOffset.y - pinned.offset) < 1 {
                    return pinned.section
                }
                self.pinned = nil
            }
            if let key = view.scrollPosition()?.key.asString {
                lastTop = section(ofRow: key)
            }
            return lastTop
        }

        func scroll(to sectionId: String) {
            guard let view else { return }
            if let page = installed[sectionId]?.pages.first { window.prefetch(page) }
            if let scroll = view.firstScroll(), let y = view.contentOffset(of: "h." + sectionId, in: scroll) {
                view.scroll(scroll, toOffset: y, animated: true)
                pinned = (sectionId, min(max(0, y), scroll.maxScrollOffset))
                return
            }
            view.setScrollPosition(LoomView.LoomScrollPosition(key: .string("h." + sectionId), offset: 0))
            view.updateNow()
            if let scroll = view.firstScroll() {
                pinned = (sectionId, scroll.scrollOffset.y)
            }
        }

        func search(query: String, category: EmojiSearchCategories.Group?, reply: @escaping (Value) -> Void) {
            let context = self.context
            let mode = self.mode
            let searchText = query.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()

            let premiumStickers: Signal<[TelegramMediaFile], NoError>
            if searchText == "premium" {
                let key: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudPremiumStickers)
                premiumStickers = context.account.postbox.combinedView(keys: [key]) |> map { view in
                    ((view.views[key] as? OrderedItemListView)?.items ?? []).compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() }
                }
            } else {
                premiumStickers = .single([])
            }

            let searchLocal: Signal<FoundStickerSets?, NoError>
            let searchRemote: Signal<FoundStickerSets?, NoError>
            let related: Signal<([FoundStickerItem], Bool), NoError>
            let isCategory = category != nil && category?.kind != .premium
            if let category, category.kind != .premium {
                searchLocal = .single(nil)
                searchRemote = .single(nil)
                related = context.engine.stickers.searchStickers(category: category) |> map { ($0.items, $0.isFinalResult) }
            } else {
                searchLocal = context.engine.stickers.searchStickerSets(query: searchText) |> map(Optional.init)
                searchRemote = .single(nil) |> then(context.engine.stickers.searchStickerSetsRemotely(query: searchText) |> delay(0.2, queue: prepareQueue) |> map(Optional.init))
                let input: Signal<String, NoError> = Signal { subscriber in
                    subscriber.putNext(currentKeyboardLanguage())
                    subscriber.putCompletion()
                    return EmptyDisposable
                } |> runOn(.mainQueue())
                related = combineLatest(AppActions.perform(.entertainmentInputSource, context)?.searchEmoji(postbox: context.account.postbox, engine: context.engine, sharedContext: context.sharedContext, query: searchText, completeMatch: searchText.count < 3, checkPrediction: false) ?? .single([]), input) |> mapToSignal { emojis, input in
                    let emoticons = panelSearchAppendingUnique([], emojis.map { $0.basicEmoji.0 }, id: { $0 })
                    return context.engine.stickers.searchStickers(query: searchText.isSingleEmoji ? nil : searchText, emoticon: emoticons, inputLanguageCode: input) |> map { ($0.items, $0.isFinalResult) }
                }
            }
            let relatedResults = Signal<([FoundStickerItem], Bool), NoError>.single(([], false)) |> then(related |> delay(0.15, queue: prepareQueue))

            let signal = combineLatest(queue: prepareQueue, searchLocal, searchRemote, relatedResults, premiumStickers) |> map { local, remote, related, premium in
                var sets = FoundStickerSets()
                if let local { sets = sets.merge(with: local) }
                if let remote { sets = sets.merge(with: remote) }
                let pending = isCategory ? !related.1 : remote == nil || !related.1
                let loading = pending && sets.entries.isEmpty && related.0.isEmpty && premium.isEmpty
                return buildSearch(SearchData(sets: sets, loading: loading, related: related.0, premium: premium), mode: mode)
            } |> deliverOnMainQueue

            searchDisposable.set(signal.start(next: { [weak self] built in
                guard let self else { return }
                self.searchFiles = built.files
                self.searchReferences = built.references
                self.packReferences.merge(built.references, uniquingKeysWith: { lhs, _ in lhs })
                for id in built.found where self.preloaded.insert(id).inserted {
                    self.preloadDisposable.add(preloadedFeaturedStickerSet(network: context.account.network, postbox: context.account.postbox, id: id).start())
                }
                reply(built.value)
            }))
        }

        func showPack(_ reference: StickerPackReference) {
            guard let peerId = chat.chatInteraction?.peerId, let preview = AppActions.perform(.entertainmentMakeStickerPackPreview, context, (peerId, [.stickers(reference)])) ?? nil else { return }
            showModal(with: preview, for: context.window)
        }

        func send(_ file: TelegramMediaFile, name: String, silent: Bool, schedule: Bool) {
            let view = cellView(name)
            if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
                if let view { showEntertainmentSlowModeTooltip(slowMode, for: view) }
                return
            }
            if !schedule, let chatInteraction = chat.chatInteraction, let cell = view as? StickersPanelCellView, let layer = cell.sticker {
                EntertainmentUIHooks.shared.launchSendFlight(chatInteraction, cell, layer.frame, layer, file.fileId)
            }
            chat.interactions?.sendSticker(file, silent, schedule, collectionId(ofMedia: name))
        }

        private func collectionId(ofMedia name: String) -> ItemCollectionId? {
            let parts = name.dropFirst(mediaPrefix.count).split(separator: ":")
            guard parts.count == 3, parts[0] == "c" else { return nil }
            let section = String(parts[1])
            for prefix in ["pack.", "found."] where section.hasPrefix(prefix) {
                return StickersPanelLoomLibrary.collectionId(String(section.dropFirst(prefix.count)))
            }
            if section == "specific" {
                return specificPack
            }
            return nil
        }

        func pinMenu(_ name: String) {
            menuSource = nil
            menuDisposable.set(nil)
            guard !name.isEmpty, let source = actionSource(name) else { return }
            menuSource = (name, source)
            if case .loading = source {
                menuDisposable.set(source.resolve { [weak self] file in self?.menuSource = (name, .file(file)) })
            }
        }

        func drag(name: String, ended: Bool, apply: @escaping (TelegramMediaFile) -> Void) {
            let source = draggedSource?.name == name ? draggedSource?.source : actionSource(name)
            draggedSource = ended ? nil : source.map { (name, $0) }
            dragDisposable.set(source?.resolve(apply))
        }

        func actionSource(_ name: String) -> Source? {
            if let menuSource, menuSource.name == name { return menuSource.source }
            if let file = (cellView(name) as? StickersPanelCellView)?.sticker?.file { return .file(file) }
            return source(media: name)
        }

        func file(media name: String) -> TelegramMediaFile? {
            guard case let .file(file)? = actionSource(name) else { return nil }
            return file
        }

        func source(media name: String) -> Source? {
            guard name.hasPrefix(mediaPrefix) else { return nil }
            let parts = name.dropFirst(mediaPrefix.count).split(separator: ":")
            guard parts.count >= 2 else { return nil }
            switch parts[0] {
            case "c":
                guard parts.count == 3, let id = Int64(parts[2]) else { return nil }
                if let pack = installed[String(parts[1])] { return pack.source(id: id, window: window) }
                return (searchFiles[id] ?? files[id]).map { .file($0) }
            case "t":
                return tabSources[String(parts[1])]
            case "g":
                return categories[String(parts[1])].map { .category($0) }
            default:
                return nil
            }
        }

        func track(_ cell: StickersPanelCell, name: String) {
            cells = cells.filter { $0.value.view != nil }
            cells[name] = WeakView(cell.view)
        }

        func cellView(_ name: String) -> NSView? {
            cells[name]?.view
        }
    }
}

final class StickersPanelCellView: NSView {
    fileprivate(set) var sticker: InlineStickerItemLayer?
    fileprivate var lite = false
    fileprivate var playable = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePlayback()
    }

    fileprivate func updatePlayback() {
        sticker?.isPlayable = window != nil && !lite && playable
    }
}

private final class StickersPanelCell: LoomNativePlaybackControl {
    private let host = StickersPanelCellView(frame: .zero)
    private let context: any AccountContextProtocol
    private var source: StickersPanelLoomLibrary.Source
    private var pending: Disposable?
    private let tint: NSColor?
    private var size: NSSize = .zero
    private var themeIdentity: Int?

    var view: NSView { host }

    init(context: any AccountContextProtocol, source: StickersPanelLoomLibrary.Source, tint: NSColor?) {
        self.context = context
        self.source = source
        self.tint = tint
        host.wantsLayer = true
        if case .loading = source {
            pending = source.resolve { [weak self] file in
                guard let self else { return }
                self.source = .file(file)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.install()
                CATransaction.commit()
            }
        }
    }

    deinit { pending?.dispose() }

    func setPlayable(_ playable: Bool) {
        guard host.playable != playable else { return }
        host.playable = playable
        host.updatePlayback()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size.width > 0, size.height > 0 else { return }
        let restyled: Bool
        if case .category = source {
            restyled = theme.identity != themeIdentity
        } else {
            restyled = false
        }
        guard size != self.size || restyled else { return }
        self.size = size
        self.themeIdentity = theme.identity
        install()
    }

    private func install() {
        guard size.width > 0, size.height > 0 else { return }
        host.sticker?.removeFromSuperlayer()
        let layer: InlineStickerItemLayer
        switch source {
        case .loading: return
        case let .file(file):
            if let tint {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .loop, textColor: tint)
            } else {
                layer = InlineStickerItemLayer(account: context.account, file: file, size: size)
            }
        case let .emoji(fileId):
            layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .loop, textColor: tint ?? .clear)
        case let .category(group):
            installCategory(group)
            return
        }
        attach(layer, lite: context.isLite(.stickers))
    }

    private func installCategory(_ group: EmojiSearchCategories.Group) {
        if let icon = group.categoryIcon() {
            host.layer?.contentsGravity = .center
            host.layer?.contentsScale = System.backingScale
            host.layer?.contents = icon
            return
        }
        let color = theme.colors.grayIcon.withAlphaComponent(0.8)
        let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: group.id, file: nil, emoji: ""), size: size, playPolicy: .toEnd(from: context.isLite(.emoji) ? .max : 0), getColors: { _ in [.init(keyPath: "", color: color)] }, ignorePreview: true)
        attach(layer, lite: false)
    }

    private func attach(_ layer: InlineStickerItemLayer, lite: Bool) {
        layer.superview = host
        layer.frame = size.bounds
        host.layer?.addSublayer(layer)
        host.sticker = layer
        host.lite = lite
        host.updatePlayback()
    }
}

private final class StickersPanelPressPreview: ModalPreviewProtocol {
    private weak var view: LoomView?
    private let file: (String) -> TelegramMediaFile?
    private let cell: (String) -> NSView?

    init(view: LoomView, file: @escaping (String) -> TelegramMediaFile?, cell: @escaping (String) -> NSView?) {
        self.view = view
        self.file = file
        self.cell = cell
    }

    func media(at point: NSPoint) -> String? {
        guard let view else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }

        func media(in element: Element) -> String? {
            if element.kind == .media, element.style.image.hasPrefix(StickersPanelLoomLibrary.mediaPrefix + "c:"), view.rect(of: element).contains(location) {
                return element.style.image
            }
            return element.children.lazy.compactMap(media).first
        }

        return media(in: view.runtime.root)
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let name = media(at: point), let file = file(name) else { return nil }
        let reference = file.stickerReference.map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? FileMediaReference.standalone(media: file)
        let anchor = cell(name)
        if file.isVideoSticker && !file.isWebm {
            return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.gif)), anchor)
        } else if file.isAnimatedSticker || file.isWebm {
            return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.animatedSticker)), anchor)
        } else if file.isStaticSticker {
            return (.file(reference, EntertainmentUIHooks.shared.previewViewType(.sticker)), anchor)
        }
        return nil
    }
}
