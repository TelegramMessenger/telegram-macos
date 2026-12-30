import ChatCore; import FeatureNavigation
import InAppSettings
import InputDataUI
import InputView
import LoomTelegramAPI
import ChatModeTypes
import Strings
import TelegramMedia
import Localization
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import FoundationUtils

final class InputContextLoomMedia: LoomSuggestionTarget {
    private static let document = try? LoomScreenSource.bundled(id: "chat.inputcontext.placement", bundle: ChatInputPanelBundle.bundle).bundledDocument()
    private let viewport = InputContextLoomMedia.document.map(LoomSuggestionViewport.init)
    private var rows = InputContextLoomRows(value: .null, kind: "", entries: [:], peers: [])
    private var flightRequest: EmojiFirstFrameRequest?
    private var offset: Value { view?.firstScroll().map { loomD($0.scrollOffset.y) } ?? .null }
    weak var view: LoomView?
    weak var helper: InputContextHelper?
    private weak var chatInteraction: ChatInteraction?
    private let widgetHeights: InputContextLoomWidgetHeights
    var onWidgetHeight: ((String, CGFloat) -> Void)?
    var transfers: (key: String, close: () -> Void) = ("", {})
    var onScroll: (() -> Void)? { get { viewport?.changed } set { viewport?.changed = newValue } }
    var inputText: String { chatInteraction?.presentation.effectiveInput.inputText ?? "" }
    var sending: [Value] { [.bool(chatInteraction?.presentationCanSchedule == true), .bool(chatInteraction.map { $0.peerId == $0.interactionContext.peerId } == true)] }
    var emojis: [String: TextInputTextCustomEmojiAttribute] { rows.emojis }

    init(chatInteraction: ChatInteraction?, widgetHeights: InputContextLoomWidgetHeights = .init()) {
        self.chatInteraction = chatInteraction
        self.widgetHeights = widgetHeights
    }

    deinit {
        flightRequest?.cancel()
        transfers.close()
    }

    func prepare(_ next: InputContextLoomRows, result: ChatPresentationInputQueryResult?, loadInlinePage: (() -> Void)? = nil, inlinePage: Bool = false) -> Bool {
        var more = loadInlinePage
        if case let .searchMessages(messages, _, _) = result {
            let state = messages.1, request = messages.2
            more = { request(state) }
        }
        let overlap = next.entries.keys.contains { rows.entries[$0] != nil }
        rows = next
        return viewport?.prepare(offset: offset, overlap: overlap, continuation: inlinePage, more: more) == true
    }

    func finishPlacement() { viewport?.finish(offset: offset, heights: view?.value(of: "paginationHeights") ?? .null) }

    func clear() {
        flightRequest?.cancel()
        flightRequest = nil
        viewport?.clear()
        rows = .init(value: .null, kind: "", entries: [:], peers: [])
        widgetHeights.clear()
    }

    func didScroll(y: CGFloat, rect: NSRect?, allowsPagination: Bool = true) {
        viewport?.scroll(loomD(y), viewport: rect.map(ChatInputRootPlanner.rectValue) ?? .null, paging: allowsPagination)
    }

    private func showSlowModeTooltip(_ id: String, slowMode: SlowMode) -> Bool {
        guard let view, let row = view.element(id: id), let scroll = view.firstScroll() else { return false }
        let rect = view.rect(of: row)
        guard rect.intersects(view.rect(of: scroll).intersection(view.bounds)) else { return false }
        showSlowModeTimeoutTooltip(slowMode, at: .init(view: view, rect: rect))
        return true
    }

    func entryAndCell(_ key: String) -> (String, InputContextEntry, Int?)? {
        let parts = key.split(separator: ":", maxSplits: 1)
        guard let id = parts.first.map(String.init), let entry = rows.entries[id] else { return nil }
        return (id, entry, parts.count == 2 ? Int(parts[1]) : nil)
    }

    var mediaViewport: CGRect? {
        guard let view, let scroll = view.firstScroll() else { return nil }
        return view.visibleRect.intersection(view.rect(of: scroll))
    }

    func mediaArtwork(_ key: String, forFlight: Bool = false) -> (view: LoomView, rect: CGRect, layer: LoomHostLayer?)? {
        guard let view, let artwork = view.element(id: key + ".artwork") ?? view.element(id: key),
              artwork.kind == .media,
              Self.key(artwork.style.image) == key || Self.frameArtworkKey(artwork) == key else { return nil }
        let frameKey = Self.frameSourceKey(artwork.style.image)
        if frameKey == nil, !LoomElementBacking(artwork, in: view).isAttached { return nil }
        let rect = view.rect(of: artwork)
        guard !rect.isEmpty, mediaViewport?.intersects(rect) == true else { return nil }
        var layer: LoomHostLayer?
        if forFlight {
            if let attached = view.attachmentLayer(for: artwork) {
                layer = attached
            } else if let frameKey {
                let scale = System.backingScale
                let flightLayer = SimpleLayer()
                flightLayer.frame = CGRect(origin: .zero, size: rect.size)
                flightLayer.contentsScale = scale
                flightRequest?.cancel()
                flightRequest = EmojiFrames.firstFrame(key: frameKey, size: rect.size, scale: scale) { [weak flightLayer] image in
                    guard let image else { return }
                    DispatchQueue.main.async { flightLayer?.contents = image }
                }
                layer = flightLayer
            }
        }
        return (view, rect, layer)
    }

    func widget(for id: String, result: ChatContextResult) -> TelegramMediaWidget? {
        guard rows.widgetIds.contains(id), InputContextEntry.allowsWidgets, case let .widget(widget, _, _, _) = result.message else { return nil }
        return widget
    }

    func widgetReported(_ key: String, expectedResult: ChatContextResult? = nil, height: CGFloat) {
        guard height.isFinite, let (id, entry, _) = entryAndCell(key), case let .contextResult(collection, result, _) = entry,
              expectedResult.map({ $0 == result }) ?? true, self.widget(for: id, result: result)?.height == 0 else { return }
        widgetHeights.set(height, for: InputContextLoomWidgetHeights.key(collection, result))
        guard view != nil else { return }
        onWidgetHeight?(id, height)
    }

    func widgetContentSize(_ id: String) -> CGSize? {
        guard case let .record(row)? = view?.value(of: "rows")?.asList?.first(where: {
            guard case let .record(candidate) = $0 else { return false }
            return candidate["id"]?.asString == id
        }), let width = row["widgetContentWidth"]?.asDouble, let height = row["widgetContentHeight"]?.asDouble,
              (1...450).contains(width),
              (HTMLWidgetSize.minimumHeight...HTMLWidgetSize.maximumHeight).contains(CGFloat(height)) else { return nil }
        return CGSize(width: width, height: height)
    }

    func preview(_ key: String) -> QuickPreviewTarget? {
        guard let (_, entry, cell) = entryAndCell(key), let cell else { return nil }
        let media: QuickPreviewMedia
        switch entry {
        case let .sticker(row) where row.results.indices.contains(cell):
            media = InputContextLoomMedia.previewMedia(row.results[cell].file)
        case let .contextMediaResult(_, _, row) where row.entries.indices.contains(cell):
            switch row.entries[cell] {
            case let .gif(_, file): media = .file(file, .gif)
            case let .sticker(_, file): media = InputContextLoomMedia.previewMedia(file, inline: true)
            case .photo: return nil
            }
        default: return nil
        }
        return (media, mediaArtwork(key).map { QuickPreviewAnchor(view: $0.view, rect: $0.rect) })
    }

    func peek() {
        guard let view, let window = view.handlerWindow, let context = chatInteraction?.context else { return }
        startModalPreviewHandle(InputContextLoomPressPreview(view: view, session: self), window: window, context: context)
    }

    private func animatedFile(_ entry: InputContextEntry, _ index: Int) -> TelegramMediaFile? {
        guard case let .emoji(_, files, _) = entry, files.indices.contains(index),
              !files[index].isPremiumEmoji || chatInteraction?.context.isPremium == true else { return nil }
        return files[index]
    }

    private func replaceQuery(_ interaction: ChatInteraction, entry: InputContextEntry, cell: Int?, text: String) {
        let input = interaction.presentation.effectiveInput
        guard let range = textInputStateContextQueryRangeAndType(input, includeContext: false)?.0 else { return }
        let string = input.inputText
        let start = input.selectionRange.lowerBound - string.utf16.distance(from: range.lowerBound, to: range.upperBound)
        if case let .emoji(clues, files, _) = entry {
            guard let cell else { return }
            let colon = range.lowerBound > string.startIndex && string[string.index(before: range.lowerBound)] == ":"
            let selection = (start - (colon ? 1 : 0)) ..< input.selectionRange.upperBound
            if let file = animatedFile(entry, cell) {
                _ = interaction.appendText(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed), selectedRange: selection)
            } else if clues.indices.contains(cell - files.count) { _ = interaction.appendText(clues[cell - files.count], selectedRange: selection) }
        } else if start > 0 { _ = interaction.appendText(text, selectedRange: start - 1 ..< input.selectionRange.upperBound + (text.isEmpty && string[range.upperBound...].hasPrefix(" ") ? 1 : 0)) }
    }

    func inlineAudio(_ key: String) -> APSingleWrapper? {
        guard let id = InputContextLoomMedia.key(key), let (_, entry, _) = entryAndCell(id),
              case let .contextResult(_, result, _) = entry, case let .audio(audio) = InlineResultItem(result),
              audio.file != nil else { return nil }
        return APSingleWrapper(resource: audio.resource, name: audio.title, performer: audio.performer, duration: audio.duration, id: result.maybeId, file: audio.file)
    }

    func playAudio(_ key: String) {
        guard let chatInteraction, let wrapper = inlineAudio(key) else { return }
        let context = chatInteraction.context
        if APController.current(context)?.playOrPause(wrapper) == true { return }
        let controller = APSingleResourceController(context: context, wrapper: wrapper, streamable: false, volume: DeviceSettings.volumeRate)
        chatInteraction.inlineAudioPlayer(controller)
        controller.start()
    }

    func viewStickerSet(_ id: String) {
        guard let chatInteraction, let (_, entry, index) = entryAndCell(id), let index, case let .sticker(row) = entry,
              row.results.indices.contains(index), let set = row.results[index].file.stickerReference else { return }
        chatInteraction.context.showStickerPacks([.stickers(set)], peerId: chatInteraction.peerId)
    }

    func choose(_ id: String, completing: Bool, replacement: String) -> Bool {
        guard let chatInteraction, let (rowID, entry, cell) = entryAndCell(id) else { return false }
        switch entry {
        case .emoji where !completing && chatInteraction.context.isInGlobalSearch: break
        case .emoji, .hashtag, .quickSearchHashtag: replaceQuery(chatInteraction, entry: entry, cell: cell, text: replacement)
        case let .peer(peer): chatInteraction.movePeerToInput(peer)
        case .command where completing && chatInteraction.presentation.state == .normal:
            let input = chatInteraction.presentation.effectiveInput
            let typed = input.inputText.prefix { !$0.isWhitespace }
            let end = typed.utf16.count
            let space = input.inputText[typed.endIndex...].first == " " ? 1 : 0
            let isCommand = end <= input.selectionRange.upperBound
                && typed.range(of: "^/([A-Za-z0-9_]+(@[A-Za-z0-9_]+)?)?$", options: .regularExpression) != nil
            _ = chatInteraction.appendText(replacement, selectedRange: 0 ..< (isCommand ? end + space : 0))
        case _ where completing: break
        case let .sticker(row):
            if let cell, row.results.indices.contains(cell) {
                chatInteraction.sendAppFile(row.results[cell].file, false, chatInteraction.presentation.effectiveInput.inputText, false, nil, nil, nil)
                chatInteraction.clearInput()
            }
        case let .contextResult(collection, result, _):
            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked { return showSlowModeTooltip(rowID, slowMode: slowMode) }
            chatInteraction.sendInlineResult(collection, result)
        case let .switchPeer(peer, action):
            if id.hasSuffix(":open") { chatInteraction.switchInlinePeer(peer, .start(parameter: action.startParam, behavior: .automatic)) }
        case let .webView(botId, _, url): if id.hasSuffix(":open") { chatInteraction.loadAndOpenInlineWebview(botId: botId, url: url) }
        case let .shortcut(shortcut):
            chatInteraction.sendMessageShortcut(shortcut)
            replaceQuery(chatInteraction, entry: entry, cell: cell, text: "")
        case .setupQuickReplies: if id.hasSuffix(":open") { chatInteraction.openEditReplies() }
        case let .command(command):
            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked { return showSlowModeTooltip(rowID, slowMode: slowMode) }
            chatInteraction.sendCommand(command)
        case let .message(message):
            chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
        case .inlineRestricted, .contextMediaResult: break
        }
        return false
    }

    func commitMedia(_ key: String, silent: Bool, schedule: Bool) -> Bool {
        guard let chatInteraction, let (_, entry, cell) = entryAndCell(key), let cell else { return false }
        if !silent && !schedule, let slow = chatInteraction.presentation.slowMode, slow.hasLocked {
            if let artwork = mediaArtwork(key) { showSlowModeTimeoutTooltip(slow, at: .init(view: artwork.view, rect: artwork.rect)) }
            else { _ = showSlowModeTooltip(key, slowMode: slow) }
            return false
        }
        switch entry {
        case let .sticker(row) where row.results.indices.contains(cell):
            let file = row.results[cell].file
            if !silent && !schedule, let artwork = mediaArtwork(key, forFlight: true) { helper?.launchSendFlight?(artwork.view, artwork.rect, artwork.layer, file.fileId) }
            chatInteraction.sendAppFile(file, silent, nil, schedule, nil, nil, nil)
            chatInteraction.clearInput()
        case let .contextMediaResult(_, collection?, row) where !silent && !schedule && row.results.indices.contains(cell):
            chatInteraction.sendInlineResult(collection, row.results[cell])
        default: return false
        }
        return true
    }

    static let prefix = "inputContextMedia:"

    static func name(_ key: String, revision: Int = 0) -> String { prefix + key + "@" + String(revision) }

    static func widgetName(_ key: String, revision: Int = 0) -> String { prefix + key + "@widget." + String(revision) }

    static func key(_ name: String) -> String? {
        guard name.hasPrefix(prefix) else { return nil }
        return name.dropFirst(prefix.count).split(separator: "@", maxSplits: 1).first.map(String.init)
    }


    static func frameSourceKey(_ source: String) -> String? {
        guard source.hasPrefix("frames:") else { return nil }
        let rest = source.dropFirst("frames:".count)
        guard let colon = rest.firstIndex(of: ":"), colon > rest.startIndex else { return nil }
        return String(rest[..<colon])
    }

    static func frameArtworkKey(_ element: Element) -> String? {
        guard frameSourceKey(element.style.image) != nil else { return nil }
        let id = element.style.id
        return id.hasSuffix(".artwork") ? String(id.dropLast(".artwork".count)) : (id.isEmpty ? nil : id)
    }

    static func layers(session: InputContextLoomMedia, context: any AccountContextProtocol) -> LoomHostedLayerFactory {
        { [weak session] element in
            guard let session, let key = Self.key(element.style.image), let (id, entry, cell) = session.entryAndCell(key) else { return nil }
            switch entry {
            case let .contextMediaResult(_, _, row):
                guard let cell, row.entries.indices.contains(cell) else { return nil }
                switch row.entries[cell] {
                case let .gif(_, file):
                    return GifPreviewPlaybackLayer(account: context.account, reference: file, playbackVisibleAncestorID: key)
                case let .photo(image): return InputContextThumbnailLayer(account: context.account, photo: image)
                case .sticker: return nil
                }
            case let .contextResult(_, result, _) where session.widget(for: id, result: result) == nil:
                switch InlineResultItem(result) {
                case let .gif(file?):
                    return GifPreviewPlaybackLayer(account: context.account, reference: .standalone(media: file), playbackVisibleAncestorID: key + ".thumbnail")
                case let .image(representation):
                    return InputContextThumbnailLayer(account: context.account, representation: representation)
                case .gif(nil), .none, .fallback, .audio: return nil
                }
            default: return nil
            }
        }
    }

    static func factory(session: InputContextLoomMedia) -> LoomNativeControlFactory {
        { [weak session] element, _ in
            guard let session, let mediaKey = Self.key(element.style.image),
                  let (id, entry, _) = session.entryAndCell(mediaKey), case let .contextResult(collection, result, _) = entry,
                  let widget = session.widget(for: id, result: result) else { return nil }
            return InputContextLoomWidgetCell(widget: widget, reportedHeight: session.widgetHeights.height(InputContextLoomWidgetHeights.key(collection, result)),
                                              viewport: { [weak session] in session?.widgetContentSize(id) }, reported: { [weak session] height in
                session?.widgetReported(mediaKey, expectedResult: result, height: height)
            })
        }
    }

    static func previewMedia(_ file: TelegramMediaFile, inline: Bool = false) -> QuickPreviewMedia {
        let reference = file.stickerReference.map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? FileMediaReference.standalone(media: file)
        if !inline, file.isVideoSticker, !file.isWebm { return .file(reference, .gif) }
        return .file(reference, file.isAnimatedSticker || file.isWebm ? .animatedSticker : .sticker)
    }
}

final class InputContextThumbnailLayer: LoomSlotArtwork {
    private let image = LoomImageLoad()
    private let account: Account
    private let photo: TelegramMediaImage
    private let thumbnail: TelegramMediaImageRepresentation?
    private let fetch = MetaDisposable()
    private var size: CGSize = .zero, scale: CGFloat = 0

    init(account: Account, photo: TelegramMediaImage, thumbnail: TelegramMediaImageRepresentation? = nil) {
        self.account = account
        self.photo = photo
        self.thumbnail = thumbnail
        super.init(image.layer, playsMedia: false)
    }

    convenience init(account: Account, representation: TelegramMediaImageRepresentation) {
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        self.init(account: account, photo: photo, thumbnail: representation)
    }

    deinit { fetch.dispose() }

    override func hostChanged() {
        image.didDisplay = { [weak host] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    override func arrangeSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size || scale != self.scale else { return }
        let reference = ImageMediaReference.standalone(media: photo)
        if let thumbnail {
            guard self.size == .zero else { return }
            self.size = size
            let box = CGSize(width: 50, height: 50)
            let corners = LoomImageOptions(radius: 2)
            image.display(chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: System.backingScale, small: true), arguments: TransformImageArguments(corners: corners, imageSize: thumbnail.dimensions.size.aspectFilled(box), boundingSize: box))
            return
        }
        let displayed = photo.representationForDisplayAtSize(.init(size))?.dimensions.size ?? size
        let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: displayed, boundingSize: size)
        image.display(chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: false), arguments: arguments, cached: cachedMedia(media: photo, arguments: arguments, scale: scale), cacheImage: { [photo] result in
            cacheMedia(result, media: photo, arguments: arguments, scale: System.backingScale)
        })
        if self.size == .zero {
            fetch.set(chatMessagePhotoInteractiveFetched(account: account, imageReference: reference).start())
        }
        self.size = size
        self.scale = scale
    }
}

private struct InputContextLoomPressPreview: QuickPreviewSource {
    weak var view: LoomView?
    weak var session: InputContextLoomMedia?

    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget? {
        guard let view, let session else { return nil }
        let location = view.convert(point, from: nil)
        guard let viewport = session.mediaViewport, viewport.contains(location) else { return nil }

        return view.elements(where: { $0.kind == .media && (InputContextLoomMedia.key($0.style.image) != nil || InputContextLoomMedia.frameArtworkKey($0) != nil) && view.rect(of: $0).contains(location) }, limit: 1)
            .first.flatMap { InputContextLoomMedia.key($0.style.image) ?? InputContextLoomMedia.frameArtworkKey($0) }.flatMap(session.preview)
    }
}
