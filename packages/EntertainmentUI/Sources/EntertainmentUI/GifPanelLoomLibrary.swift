import Cocoa
import ChatPermissions
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import FoundationUtils
import InlineMediaGrid
import FeatureNavigation
import InputDataUI
import ChatModeTypes
import LoomCore
import LoomTelegram
import LoomUI

public struct GIFKeyboardConfiguration : Equatable {
    public static var defaultValue: GIFKeyboardConfiguration {
        return GIFKeyboardConfiguration(emojis: [])
    }

    public let emojis: [String]

    fileprivate init(emojis: [String]) {
        self.emojis = emojis.map { $0.fixed }
    }

    public static func with(appConfiguration: AppConfiguration) -> GIFKeyboardConfiguration {
        if let data = appConfiguration.data, let value = data["gif_search_emojies"] as? [String] {
            return GIFKeyboardConfiguration(emojis: value.map { $0.fixed })
        } else {
            return .defaultValue
        }
    }
}

final class GifPanelChat {
    var interactions: EntertainmentInteractions?
    weak var chatInteraction: (any ChatInteractionProtocol)?
}

enum GifPanelLoomLibrary {
    static let layoutWidth: CGFloat = 350
    static let mediaPrefix = "gif:"

    static func make(context: any AccountContextProtocol, mode: EntertainmentViewControllerMode, chat: GifPanelChat, bottomInset: CGFloat) -> (state: [String: Value], libraries: LoomLibraries, media: LoomNativeControlFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.gifPanel])
        let session = Session(context: context, chat: chat)
        let postbox = context.account.postbox
        let savedKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudRecentGifs)

        libraries.implementSource("gifPanel.saved") { args, _, update in
            guard args.first?.isTruthy == true else {
                update(.record(["items": .list([]), "limit": .int(0), "premiumLimit": .int(0)]))
                return {}
            }
            let disposable = (postbox.combinedView(keys: [savedKey]) |> deliverOnMainQueue).start(next: { [weak session] view in
                guard let session, let list = view.views[savedKey] as? OrderedItemListView else { return }
                let results: [ChatContextResult] = list.items.compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() }.map { file in
                    .internalReference(ChatContextResult.InternalReference(queryId: 0, id: "gif-panel", type: "gif", title: nil, description: nil, image: nil, file: file, message: .auto(caption: "", entities: nil, replyMarkup: nil)))
                }
                update(.record([
                    "items": .list(session.register(results, feed: "recent", replacing: true)),
                    "limit": .int(Int(context.premiumLimits.saved_gifs_limit_default)),
                    "premiumLimit": .int(Int(context.premiumLimits.saved_gifs_limit_premium)),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("gifPanel.emojis") { args, call, update in
            guard args.first?.isTruthy == true else { return {} }
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let emojis = GIFKeyboardConfiguration.with(appConfiguration: context.appConfiguration).emojis
            let signal = context.engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> map { info -> [TelegramMediaFile] in
                guard case let .result(_, items, _) = info else { return [] }
                return emojis.compactMap { emoji in
                    items.first(where: { $0.file._parse().stickerText == emoji })?.file._parse()
                }
            }
            let disposable = (signal |> deliverOnMainQueue).start(next: { tabs in
                update(.list(tabs.map { file in
                    .record([
                        "id": .string("emoji." + String(file.fileId.id)),
                        "media": .string(files?.register(file) ?? LoomStickerFiles.name(file)),
                        "query": .string(file.stickerText ?? ""),
                        "label": .string(file.customEmojiText ?? file.stickerText ?? ""),
                    ])
                }))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("gifPanel.restriction") { _, _, update in
            if let chat = chat.chatInteraction, let peer = chat.presentationPeer {
                update(.string(permissionText(from: peer, for: .banSendGifs, cachedData: chat.presentationCachedData) ?? ""))
            } else {
                update(.string(""))
            }
            return {}
        }

        libraries.implementSource("gifPanel.released") { _, _, update in
            session.lifecycle.attach(release: { [weak session] in
                session?.release()
                update(.bool(true))
            }, rebuild: { [weak session] in
                update(.bool(false))
                DispatchQueue.main.async { session?.lifecycle.didApplyTransition() }
            })
            return { [weak session] in session?.lifecycle.invalidate() }
        }

        libraries.implementAction("gifPanel.visibility") { args, _ in
            switch args[0].text {
            case "willAppear": session.lifecycle.willAppear()
            case "willDisappear": session.lifecycle.willDisappear()
            case "hostWillAppear": session.lifecycle.hostWillAppear()
            case "hostWillDisappear": session.lifecycle.hostWillDisappear()
            case "prepare": session.lifecycle.prepare(onStage: { _ in })
            default: break
            }
        }

        libraries.implementAction("gifPanel.search") { args, call in
            let event = args[0].text, key = args[1].text, query = args[2].text, offset = args[3].text
            let generation = args[4]
            var signal = context.engine.stickers.searchGifs(query: query, nextOffset: offset)
            if args[5].isTruthy {
                signal = signal |> delay(0.2, queue: .mainQueue())
            }
            session.generations[key] = generation
            let reply: (ChatContextResultCollection?) -> Void = { [weak session] result in
                guard let session, session.generations[key] == generation else { return }
                session.generations.removeValue(forKey: key)
                let items = session.register(result?.results ?? [], feed: key, replacing: offset.isEmpty)
                call.send(event, [.string(key), .string(query), .string(offset), generation, .list(items), .string(result?.nextOffset ?? "")])
            }
            session.requests.set((signal |> take(1) |> deliverOnMainQueue).start(next: reply, completed: { reply(nil) }), forKey: key)
        }

        libraries.implementAction("gifPanel.cancel") { args, _ in
            session.cancel(args[0].text)
        }

        libraries.implementAction("gifPanel.keepTab") { args, _ in
            session.keepTab(args[0].text)
        }

        libraries.implementAction("gifPanel.pinMenu") { args, _ in
            session.menuFile = session.file(id: args[0].text)
        }

        libraries.implement("gifPanel.rows") { args in
            .list(session.rows(args[0].asList ?? []))
        }

        libraries.implementAction("gifPanel.send") { args, call in
            let event = args[0].text
            guard let file = session.file(id: args[1].text) else {
                call.send(event, [.bool(false)])
                return
            }
            let silent = args[2].isTruthy, schedule = args[3].isTruthy
            let view = session.cellView(args[1].text)
            if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
                if let anchor = view ?? (call.origin as? NSView) { showEntertainmentSlowModeTooltip(slowMode, for: anchor) }
                call.send(event, [.bool(false)])
                return
            }
            if !schedule, let chatInteraction = chat.chatInteraction, let view {
                EntertainmentUIHooks.shared.launchSendFlight(chatInteraction, view, view.bounds, view.layer, file.fileId)
            }
            chat.interactions?.sendGIF(file, silent, schedule)
            call.send(event, [.bool(true)])
        }

        libraries.implementAction("gifPanel.close") { _, _ in
            chat.interactions?.close()
        }

        libraries.implementAction("gifPanel.caption") { args, call in
            guard let file = session.file(id: args[1].text), let chatInteraction = chat.chatInteraction,
                  let preview = EntertainmentUIHooks.shared.makePreviewSender(file, chatInteraction) else { return }
            showModal(with: preview, for: context.window)
            call.send(args[0].text, [])
        }

        libraries.implementAction("gifPanel.save") { args, _ in
            guard let file = session.file(id: args[0].text) else { return }
            _ = addSavedGif(postbox: postbox, fileReference: FileMediaReference.savedGif(media: file)).start()
        }

        libraries.implementAction("gifPanel.remove") { args, _ in
            guard let mediaId = session.file(id: args[0].text)?.id else { return }
            _ = removeSavedGif(postbox: postbox, mediaId: mediaId).start()
        }

        libraries.implementAction("gifPanel.limitNotice") { _, _ in
            showModalText(for: context.window, text: L.chat.contextFavoriteGifsLimitInfo("\(context.premiumLimits.saved_gifs_limit_premium)"), title: L.chat.contextFavoriteGifsLimitTitle, callback: { _ in
                AppActions.perform(.featureShowPremiumLimit, context, (.savedGifs, nil))
            })
        }

        libraries.implementAction("gifPanel.saveAs") { args, _ in
            guard let file = session.file(id: args[0].text) else { return }
            saveAs(file, account: context.account)
        }

        libraries.implementAction("gifPanel.peek") { _, call in
            guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
            let preview = GifPanelPressPreview(view: view) { [weak session] name in session?.file(media: name) }
            startModalPreviewHandle(preview, window: window, context: context)
        }

        libraries.implementAction("gifPanel.drag") { args, call in
            guard let file = session.file(id: args[0].text), let dragItem = chat.interactions?.dragItem,
                  let window = (call.origin as? NSView)?.window else { return }
            let point = window.mouseLocationOutsideOfEventStream
            session.dragFile = args[1].isTruthy ? nil : file
            dragItem(.file(file), nil, args[1].isTruthy ? .ended(point) : .moved(point))
        }

        libraries.implementAction("gifPanel.scrollToTop") { _, call in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return }
            screen.pageScrollToTop(animated: true, completion: { _ in })
        }

        let media: LoomNativeControlFactory = { [weak session] element, _ in
            guard let session, element.style.image.hasPrefix(mediaPrefix), let file = session.file(media: element.style.image) else { return nil }
            let cell = GifPanelCell(context: context, file: file)
            session.track(cell, id: String(element.style.image.dropFirst(mediaPrefix.count)))
            return cell
        }
        let modeName: String
        switch mode {
        case .common: modeName = "common"
        case .selectAvatar: modeName = "selectAvatar"
        case .stories: modeName = "stories"
        case .intro: modeName = "intro"
        }
        return (["mode": .string(modeName), "bottomInset": .int(Int(bottomInset))], libraries, media)
    }

    static func id(_ result: ChatContextResult) -> String {
        if case let .internalReference(value) = result, let file = value.file {
            return "\(file.fileId.namespace)_\(file.fileId.id)"
        }
        return "result_" + result.id
    }

    private final class WeakCell {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }

    fileprivate final class Session {
        let context: any AccountContextProtocol
        let chat: GifPanelChat
        let lifecycle = EmojiesDataLifecycle()
        private(set) var requests = DisposableDict<String>()
        private(set) var results: [String: ChatContextResult] = [:]
        var generations: [String: Value] = [:]
        private var feedIDs: [String: Set<String>] = [:]
        var menuFile: TelegramMediaFile?
        var dragFile: TelegramMediaFile?
        private var cells: [String: WeakCell] = [:]

        init(context: any AccountContextProtocol, chat: GifPanelChat) {
            self.context = context
            self.chat = chat
        }

        deinit {
            requests.dispose()
            lifecycle.invalidate()
        }

        func register(_ incoming: [ChatContextResult], feed: String, replacing: Bool) -> [Value] {
            var seen = Set<String>()
            var items: [Value] = []
            for result in incoming {
                let id = GifPanelLoomLibrary.id(result)
                guard seen.insert(id).inserted else { continue }
                results[id] = result
                let hasFile = resultFile(result) != nil
                items.append(.record(["id": .string(id), "file": .bool(hasFile)]))
            }
            if replacing {
                let previous = feedIDs.updateValue(seen, forKey: feed)
                if let previous { discardUnowned(previous.subtracting(seen)) }
            } else {
                feedIDs[feed, default: []].formUnion(seen)
            }
            return items
        }

        private func discardUnowned(_ ids: Set<String>) {
            for id in ids where !feedIDs.values.contains(where: { $0.contains(id) }) {
                results.removeValue(forKey: id)
            }
        }

        private func discard(_ key: String) {
            if let ids = feedIDs.removeValue(forKey: key) { discardUnowned(ids) }
        }

        func keepTab(_ tab: String) {
            for key in feedIDs.keys where key != "recent" && key != "search" && key != tab {
                discard(key)
            }
        }

        func cancel(_ key: String) {
            if key.isEmpty {
                generations.removeAll()
                requests.dispose()
                requests = DisposableDict()
            } else {
                generations.removeValue(forKey: key)
                requests.set(nil, forKey: key)
                discard(key)
            }
        }

        func release() {
            cancel("")
            results.removeAll()
            feedIDs.removeAll()
            menuFile = nil
            dragFile = nil
            cells.removeAll()
        }

        private func resultFile(_ result: ChatContextResult?) -> TelegramMediaFile? {
            guard case let .internalReference(value)? = result else { return nil }
            return value.file
        }

        func file(id: String) -> TelegramMediaFile? {
            if let file = resultFile(results[id]) { return file }
            for case let file? in [menuFile, dragFile] where id == "\(file.fileId.namespace)_\(file.fileId.id)" {
                return file
            }
            return nil
        }

        func file(media name: String) -> TelegramMediaFile? {
            guard name.hasPrefix(GifPanelLoomLibrary.mediaPrefix) else { return nil }
            return file(id: String(name.dropFirst(GifPanelLoomLibrary.mediaPrefix.count)))
        }

        func track(_ cell: GifPanelCell, id: String) {
            cells = cells.filter { $0.value.view != nil }
            cells[id] = WeakCell(cell.content)
        }

        func cellView(_ id: String) -> NSView? {
            cells[id]?.view
        }

        func rows(_ items: [Value]) -> [Value] {
            let ids = items.compactMap { item -> String? in
                guard case let .record(fields) = item else { return nil }
                return fields["id"]?.text
            }
            let values = ids.compactMap { results[$0] }
            let peer = context.myPeer.flatMap { PeerReference($0) } ?? .user(id: context.peerId.id._internalGetInt64Value(), accessHash: 0)
            let rows = makeMediaEnties(values, peer: peer, isSavedGifs: true, initialSize: NSMakeSize(GifPanelLoomLibrary.layoutWidth, 100))
            var index = 0
            return rows.map { row in
                var height: CGFloat = 120
                for size in row.sizes {
                    height = min(height, size.height)
                }
                var cells: [Value] = []
                var start: CGFloat = 0
                for (i, result) in row.results.enumerated() where i < row.sizes.count {
                    let id = GifPanelLoomLibrary.id(result)
                    let x = start.rounded()
                    let end = (start + row.sizes[i].width).rounded()
                    cells.append(.record([
                        "id": .string(id),
                        "media": .string(GifPanelLoomLibrary.mediaPrefix + id),
                        "x": .double(Double(x)),
                        "width": .double(Double(end - x)),
                        "file": .bool(resultFile(result) != nil),
                    ]))
                    start += row.sizes[i].width
                }
                index += row.results.count
                let first = row.results.first.map(GifPanelLoomLibrary.id) ?? String(index)
                return .record([
                    "id": .string(first),
                    "height": .double(Double(height.rounded())),
                    "total": .double(Double(start)),
                    "cells": .list(cells),
                ])
            }
        }
    }
}

private final class GifPanelCellView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class GifPanelCell: LoomNativeControl {
    private let host = GifPanelCellView(frame: .zero)
    private let gif = GIFContainerView()
    private let context: any AccountContextProtocol
    private let reference: FileMediaReference
    private var size: NSSize = .zero

    var view: NSView { host }
    var content: NSView { gif }

    init(context: any AccountContextProtocol, file: TelegramMediaFile) {
        self.context = context
        self.reference = FileMediaReference.savedGif(media: file)
        gif.userInteractionEnabled = false
        gif.background = .clear
        host.addSubview(gif)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        gif.update(with: reference, size: size, viewSize: size, context: context)
        gif.frame = CGRect(origin: .zero, size: size)
    }
}

private final class GifPanelPressPreview: ModalPreviewProtocol {
    private weak var view: LoomView?
    private let file: (String) -> TelegramMediaFile?

    init(view: LoomView, file: @escaping (String) -> TelegramMediaFile?) {
        self.view = view
        self.file = file
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let view else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }

        func media(in element: Element) -> TelegramMediaFile? {
            if element.kind == .media && view.rect(of: element).contains(location) {
                return file(element.style.image)
            }
            return element.children.lazy.compactMap(media).first
        }

        guard let file = media(in: view.runtime.root) else { return nil }
        return (.file(FileMediaReference.savedGif(media: file), EntertainmentUIHooks.shared.previewViewType(.gif)), nil)
    }
}
