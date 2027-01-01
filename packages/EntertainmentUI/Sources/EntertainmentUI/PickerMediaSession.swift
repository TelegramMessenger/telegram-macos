import ChatModeTypes
import ChatPermissions
import Foundation
import GifPickerState
import InputDataUI
import LoomApp
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils

public final class PickerMediaSession: LoomBoundLibrary, LoomAppDataHost {
    private let context: any AccountContextProtocol
    private let chat: StickersPanelChat
    private let releaseDelay: Double?
    private var requests = DisposableDict<String>()
    private let frames = PickerFrames()
    private let categories = MetaDisposable()
    private var gifFiles = GifPickerFiles<TelegramMediaFile>()

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let chat: StickersPanelChat = arguments.native("chat") else { return nil }
        (self.context, self.chat, releaseDelay) = (context, chat, arguments.native("releaseDelay"))
    }

    deinit {
        requests.dispose()
        categories.dispose()
    }

    public func observe(_ request: LoomReadRequest, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if request.operation == .gifRestriction {
            let banned = chat.chatInteraction.flatMap { bannedPermission(from: $0.presentationPeer?.restrictionPeer, for: .banSendGifs, cachedData: $0.presentationCachedData) }
            update(["ban": banned.map { ["untilDate": .int(Int($0.until)), "personal": .bool($0.personal)] } ?? .null,
                    "canSchedule": .bool(chat.chatInteraction?.presentationCanSchedule == true)])
            return {}
        }
        guard case .savedGifs(true) = request.fields else {
            update(.null)
            return {}
        }
        let saved = PickerEmojiData.orderedMedia(context.engine, listId: Namespaces.OrderedItemList.CloudRecentGifs)
        return (saved |> deliverOnMainQueue).start(next: { [weak self] entries in
            var page = AnimationPage()
            for entry in entries { page.append(entry.media._parse(), type: "gif", photo: false, media: true) }
            self?.gifFiles.bind("recent", page.files, true)
            update(["items": .list(page.items)])
        }).dispose
    }

    public func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .setGifSaved(let inputId, let inputSaved):
            guard let file = gifFiles.file(inputId) else { return }
            if inputSaved {
                _ = toggleGifSaved(account: context.account, fileReference: .savedGif(media: file), saved: true).startStandalone()
            } else {
                _ = context.engine.stickers.removeSavedGif(id: file.fileId).startStandalone()
            }
        case .cancelGifSearch(let inputKey):
            self.request(inputKey, nil)
        case .searchGifs(let inputEvent, let inputKey, let inputQuery, let inputCursor, let generation, let seconds):
            var search = context.engine.stickers.searchGifs(query: inputQuery, nextOffset: inputCursor)
            if seconds > 0 { search = search |> delay(seconds, queue: .mainQueue()) }
            let task = MetaDisposable()
            self.request(inputKey, task)
            task.set((search |> then(.single(nil)) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] collection in
                var page = AnimationPage()
                for result in collection?.results ?? [] {
                    switch result {
                    case let .externalReference(item):
                        page.append(nil, result: result.id, type: item.type, photo: item.content?.dimensions != nil, media: item.content != nil)
                    case let .internalReference(item):
                        page.append(item.file, result: result.id, type: item.type, photo: item.image?.representations.isEmpty == false, media: item.file != nil)
                    }
                }
                self?.gifFiles.bind(inputKey, page.files, inputCursor.isEmpty)
                call.send(inputEvent, [.string(inputKey), .string(inputQuery), .string(inputCursor), .int(generation), .list(page.items), .string(collection?.nextOffset ?? "")])
            }))
        default: break
        }
    }

    private func request(_ key: String, _ task: Disposable?) {
        if key.isEmpty { requests.dispose(); requests = DisposableDict(); return }
        requests.set(task, forKey: key)
        if task == nil { gifFiles.dropFeed(key) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        if let releaseDelay { screen.state["releaseDelay"] = .double(releaseDelay) }
        screen.media = { [weak self] element, _ in
            guard let self else { return nil }
            return gifFiles.media(element.style.image).map { AnimationPlayback(context: self.context, file: $0) }
        }
    }

    public func attach(_ screen: LoomScreenController) {
        screen._frameRect = NSMakeRect(0, 0, 350, 350)
        categories.set((context.engine.stickers.emojiSearchCategories(kind: .emoji) |> deliverOnMainQueue).start(next: { [weak screen, frames, context] categories in
            screen?.set("groups", categories?.pickerRows { frames.category($0, context: context) } ?? [])
        }))
        screen.onEvent = { [weak self, weak screen] event, args in
            guard let self, let screen, let view = screen.loomView else { return }
            let id = args.first?.text ?? ""
            switch event {
            case "release":
                request("", nil)
                gifFiles.release()
                screen.handle("released", [true])
            case "rebuild": screen.handle("released", [false])
            case "retainMedia": gifFiles.retainFeeds(Set(args.first?.asList?.map(\.text) ?? []))
            case "pinMenu": gifFiles.pinMenu(id)
            case "closePicker": chat.interactions?.close()
            case "scrollToTop": screen.pageScrollToTop(animated: true, completion: { _ in })
            case "sendMedia":
                guard args.count == 3, let file = gifFiles.file(id) else { screen.handle("sent", [false]); return }
                let cell = view.element(id: id).flatMap { view.nativeView(for: $0) }
                if let slowMode = chat.chatInteraction?.presentationSlowMode, slowMode.hasLocked {
                    showSlowModeTimeoutTooltip(slowMode, at: .init(view: cell ?? view, rect: (cell ?? view).bounds))
                    screen.handle("sent", [false])
                    return
                }
                let scheduled = args[2].isTruthy
                if !scheduled, let interaction = chat.chatInteraction, let cell {
                    interaction.sendFlight?.launch(from: cell, cell.layer, mediaId: file.fileId)
                }
                chat.interactions?.sendGIF(file, args[1].isTruthy, scheduled)
                screen.handle("sent", [true])
            case "captionMedia":
                guard let file = gifFiles.file(id), let interaction = chat.chatInteraction,
                      let preview = LoomScreens.modal("media.preview_sender", context: context, native: ["appFile": file, "interaction": interaction]) else { return }
                LoomScreens.present(preview, for: context.window)
                screen.handle("captioned")
            case "saveAs":
                if let file = gifFiles.file(id) { saveAs(file, account: context.account) }
            case "peek":
                guard let window = screen.window else { return }
                let preview = PickerPressPreview(view: view, picker: .gif) { [weak self] in self?.gifFiles.media($0) }
                startModalPreviewHandle(preview, window: window, context: context)
            case "dragMedia":
                guard args.count == 2, let file = gifFiles.file(id), let dragItem = chat.interactions?.dragItem, let window = view.window else { return }
                let point = window.mouseLocationOutsideOfEventStream, ended = args[1].isTruthy
                gifFiles.pinDrag(id, file, ended: ended)
                dragItem(.file(file), nil, ended ? .ended(point) : .moved(point))
            default: break
            }
        }
    }
}

private final class AnimationPlayback: EntertainmentHostedPageControl, LoomNativePlaybackControl {
    private let surface = LoomLayerSlot()
    private let gif: GifPreviewPlaybackLayer
    private var size: NSSize = .zero
    private var playableSince: TimeInterval?

    override var followsAncestorMotion: Bool { false }

    init(context: any AccountContextProtocol, file: TelegramMediaFile) {
        gif = GifPreviewPlaybackLayer(account: context.account, reference: .savedGif(media: file), needsKeyWindow: false)
        super.init(hosting: surface.view)
        if let layer = surface.view.layer {
            layer.addSublayer(gif.content)
            gif.offerSnapshot(for: layer)
        }
        surface.onMove = { [weak self] changed in if changed { self?.attach() } }
        surface.onResize = { [weak self] _ in self?.layout() }
    }

    func setPlayable(_ playable: Bool) {
        if playable != (playableSince != nil) { playableSince = playable ? ProcessInfo.processInfo.systemUptime : nil }
        gif.startDelay = 0.05
        gif.setPlayable(playable)
    }

    override func updateSlot(_ slot: any LoomMediaSlot, theme: LoomTheme, animated: Bool) {
        let size = slot.frame.size
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        gif.updateSlot(slot, size: size, scale: surface.view.backingScaleFactor, space: deviceColorSpace, theme: theme)
        (gif.content.cornerRadius, gif.content.masksToBounds) = (0, false)
        layout()
    }

    private func attach() {
        gif.attached(to: surface.view.window == nil ? nil : surface.view)
        gif.startDelay = playableSince.map { max(0, $0 + 0.05 - ProcessInfo.processInfo.systemUptime) } ?? 0.05
        gif.setPlayable(playableSince != nil)
    }

    private func layout() { gif.fit(surface.view.bounds) }
}

private struct AnimationPage {
    var items: [Value] = []
    var files: [String: TelegramMediaFile] = [:]
    private var seen = Set<String>()

    mutating func append(_ file: TelegramMediaFile?, result: String = "", type: String, photo: Bool, media: Bool) {
        let id = file.map { "\($0.fileId.namespace)_\($0.fileId.id)" } ?? "result_" + result
        guard seen.insert(id).inserted else { return }
        files[id] = file
        items.append(["id": .string(id), "file": .bool(file != nil), "type": .string(type), "hasPhoto": .bool(photo), "hasMedia": .bool(media)])
    }
}
