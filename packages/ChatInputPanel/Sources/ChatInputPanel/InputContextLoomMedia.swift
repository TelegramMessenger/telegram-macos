import Cocoa
import ChatCore
import InputDataUI
import InputView
import LoomTelegramAPI
import ChatModeTypes
import Strings
import TelegramMedia
import HTMLBubbles
import InlineStickerLayer
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils

final class InputContextLoomMedia: LoomSuggestionTarget {
    private static let document = try? LoomScreenSource.bundled(id: "chat.inputcontext.placement", bundle: ChatInputPanelBundle.bundle).bundledDocument()
    private let viewport = InputContextLoomMedia.document.map(LoomSuggestionViewport.init)
    private var rows = InputContextLoomRows(value: .null, kind: "", entries: [:], peers: [])
    private var offset: Value { view?.firstScroll().map { loomD($0.scrollOffset.y) } ?? .null }
    weak var view: LoomView?
    weak var helper: InputContextHelper?
    private weak var chatInteraction: (any InputContextInteraction)?
    private let widgetHeights: InputContextLoomWidgetHeights
    private let onSearchMessageSelected: (Message) -> Void
    var onWidgetHeight: ((String, CGFloat) -> Void)?
    var transfers: (key: String, close: () -> Void) = ("", {})
    var onScroll: (() -> Void)? { get { viewport?.changed } set { viewport?.changed = newValue } }
    var inputText: String { chatInteraction?.presentation.effectiveInput.inputText ?? "" }
    var emojis: [String: TextInputTextCustomEmojiAttribute] { rows.emojis }

    init(chatInteraction: (any InputContextInteraction)?, widgetHeights: InputContextLoomWidgetHeights = .init(), onSearchMessageSelected: @escaping (Message) -> Void) {
        self.chatInteraction = chatInteraction
        self.widgetHeights = widgetHeights
        self.onSearchMessageSelected = onSearchMessageSelected
    }

    deinit { transfers.close() }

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

    func finishPlacement() { viewport?.finish(offset: offset, heights: view?.runtime.value(of: "paginationHeights") ?? .null) }

    func clear() {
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
        showSlowModeTimeoutTooltip(slowMode, for: view, rect: rect)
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

    func mediaArtwork(_ key: String) -> (view: LoomView, rect: CGRect, layer: CALayer)? {
        guard let view, let artwork = view.element(id: key + ".artwork") ?? view.element(id: key),
              artwork.kind == .media, InputContextLoomMedia.key(artwork.style.image) == key,
              let layer = artwork.renderObject as? CALayer, layer.superlayer != nil else { return nil }
        let rect = view.rect(of: artwork)
        guard !rect.isEmpty, mediaViewport?.intersects(rect) == true else { return nil }
        return (view, rect, layer)
    }

    func widget(for id: String, result: ChatContextResult) -> TelegramMediaWidget? {
        guard rows.widgetIds.contains(id), InputContextEntry.allowsWidgets, case let .widget(widget, _, _, _) = result.message else { return nil }
        return widget
    }

    func reportedWidgetHeight(_ collection: ChatContextResultCollection, _ result: ChatContextResult) -> CGFloat? {
        widgetHeights.height(InputContextLoomWidgetHeights.key(collection, result))
    }

    func widgetReported(_ key: String, expectedResult: ChatContextResult? = nil, height: CGFloat) {
        guard height.isFinite, let (id, entry, _) = entryAndCell(key), case let .contextResult(collection, result, _) = entry,
              expectedResult.map({ $0 == result }) ?? true, self.widget(for: id, result: result)?.height == 0 else { return }
        widgetHeights.set(height, for: InputContextLoomWidgetHeights.key(collection, result))
        guard view != nil else { return }
        onWidgetHeight?(id, height)
        helper?.updateLayout(animated: false)
    }

    func widgetContentSize(_ id: String) -> CGSize? {
        guard case let .record(row)? = view?.runtime.value(of: "rows")?.asList?.first(where: {
            guard case let .record(candidate) = $0 else { return false }
            return candidate["id"]?.asString == id
        }), let width = row["widgetContentWidth"]?.asDouble, let height = row["widgetContentHeight"]?.asDouble,
              (1...450).contains(width),
              (HTMLWidgetPayload.minimumHeight...HTMLWidgetPayload.maximumHeight).contains(CGFloat(height)) else { return nil }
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
        guard let view, let window = view.window as? Window, let context = chatInteraction?.context else { return }
        startModalPreviewHandle(InputContextLoomPressPreview(view: view, session: self), window: window, context: context)
    }

    private func animatedFile(_ entry: InputContextEntry, _ index: Int) -> TelegramMediaFile? {
        guard case let .emoji(_, files, _) = entry, files.indices.contains(index),
              !files[index].isPremiumEmoji || chatInteraction?.context.isPremium == true else { return nil }
        return files[index]
    }

    func animatedClue(_ key: String, file name: String) -> TelegramMediaFile? {
        guard let (_, entry, index) = entryAndCell(key), let index, let file = animatedFile(entry, index), Self.clueFile(file) == name else { return nil }
        return file
    }

    private func replaceQuery(_ interaction: any InputContextInteraction, entry: InputContextEntry, cell: Int?, text: String) {
        let input = interaction.presentation.effectiveInput
        guard let range = ChatInputPanelHooks.shared.contextQueryRange(input, false) else { return }
        let string = input.inputText
        let length = string.utf16.distance(from: range.lowerBound, to: range.upperBound)
        let start = input.selectionRange.lowerBound - length
        if case let .emoji(clues, files, _) = entry {
            guard let cell else { return }
            let colon = range.lowerBound > string.startIndex && string[string.index(before: range.lowerBound)] == ":"
            let selection = (start - (colon ? 1 : 0)) ..< input.selectionRange.upperBound
            if let file = animatedFile(entry, cell) {
                _ = interaction.appendText(.animated(file, text: (file.customEmojiText ?? file.stickerText ?? clown).fixed), selectedRange: selection)
            } else if clues.indices.contains(cell - files.count) { _ = interaction.appendText(clues[cell - files.count], selectedRange: selection) }
        } else if start > 0 { _ = interaction.appendText(text, selectedRange: start - 1 ..< input.selectionRange.upperBound) }
    }

    func inlineAudio(_ key: String) -> APSingleWrapper? {
        guard let id = InputContextLoomMedia.key(key), let (_, entry, _) = entryAndCell(id),
              case let .contextResult(_, result, _) = entry else { return nil }
        guard case let .audio(wrapper) = InputContextLoomInlineItem(result), wrapper.file != nil else { return nil }
        return wrapper
    }

    func playAudio(_ key: String) {
        guard let chatInteraction, let wrapper = inlineAudio(key) else { return }
        let context = chatInteraction.context
        if ChatMediaUIHooks.shared.getAudioPlayer(context)?.playOrPause(wrapper) == true { return }
        let controller = APSingleResourceController(context: context, wrapper: wrapper, streamable: false)
        chatInteraction.inlineAudioPlayer(controller)
        controller.start()
    }

    func viewStickerSet(_ id: String) {
        guard let chatInteraction, let (_, entry, index) = entryAndCell(id), let index, case let .sticker(row) = entry,
              row.results.indices.contains(index), let set = row.results[index].file.stickerReference else { return }
        ChatMediaUIHooks.shared.showStickerPack(chatInteraction.context, chatInteraction.peerId, [.stickers(set)])
    }

    func choose(_ id: String, completing: Bool, replacement: String) -> Bool {
        guard let chatInteraction, let (rowID, entry, cell) = entryAndCell(id) else { return false }
        switch entry {
        case .emoji where !completing && chatInteraction.context.isInGlobalSearch: break
        case .emoji, .hashtag, .quickSearchHashtag: replaceQuery(chatInteraction, entry: entry, cell: cell, text: replacement)
        case let .peer(peer): chatInteraction.movePeerToInput(peer)
        case .command where completing: chatInteraction.updateInput(with: replacement)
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
            chatInteraction.clearInput()
        case .setupQuickReplies: if id.hasSuffix(":open") { chatInteraction.openEditReplies() }
        case let .command(command):
            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked { return showSlowModeTooltip(rowID, slowMode: slowMode) }
            chatInteraction.sendCommand(command)
        case let .message(message):
            onSearchMessageSelected(message)
            chatInteraction.focusMessageId(nil, .init(messageId: message.id, string: nil), .CenterEmpty)
        case .inlineRestricted, .contextMediaResult: break
        }
        return false
    }

    func commitMedia(_ key: String, silent: Bool, schedule: Bool) -> Bool {
        guard let chatInteraction, let (_, entry, cell) = entryAndCell(key), let cell else { return false }
        if !silent && !schedule, let slow = chatInteraction.presentation.slowMode, slow.hasLocked {
            if let artwork = mediaArtwork(key) { showSlowModeTimeoutTooltip(slow, for: artwork.view, rect: artwork.rect) }
            else { _ = showSlowModeTooltip(key, slowMode: slow) }
            return false
        }
        switch entry {
        case let .sticker(row) where row.results.indices.contains(cell):
            let file = row.results[cell].file
            if !silent && !schedule, let artwork = mediaArtwork(key) { chatInteraction.launchMediaSendFlight(artwork.view, artwork.rect, artwork.layer, file.fileId) }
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

    static let cluePrefix = "inputContextClue:"

    static func clueFile(_ file: TelegramMediaFile) -> String { String(file.fileId.namespace) + "_" + String(file.fileId.id) }

    static func clueName(_ key: String, file: TelegramMediaFile) -> String { cluePrefix + key + "@" + clueFile(file) }

    static func clue(_ name: String) -> (key: String, file: String)? {
        guard name.hasPrefix(cluePrefix) else { return nil }
        let parts = name.dropFirst(cluePrefix.count).split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    static let stickerShimmer = InlineStickerItemLayer.Shimmer(circle: false, blankCornerRadius: 10)

    static func layers(session: InputContextLoomMedia, context: any AccountContextProtocol) -> LoomHostedLayerFactory {
        { [weak session] element in
            guard let session else { return nil }
            if let clue = InputContextLoomMedia.clue(element.style.image), let file = session.animatedClue(clue.key, file: clue.file) {
                return LoomAnimatedEmoji(InlineStickerItemLayer(account: context.account, file: file, size: element.frame.size))
            }
            guard let key = Self.key(element.style.image), let (id, entry, cell) = session.entryAndCell(key) else { return nil }
            switch entry {
            case let .sticker(row):
                guard let cell, row.results.indices.contains(cell), element.style.id == key + ".artwork" else { return nil }
                return InputContextLoomStickerLayer(context: context, file: row.results[cell].file,
                                                    animatesInLiteMode: session.helper?.isHostedByChatComposer == true, shimmer: Self.stickerShimmer)
            case let .contextMediaResult(_, _, row):
                guard let cell, row.entries.indices.contains(cell) else { return nil }
                switch row.entries[cell] {
                case let .gif(_, file):
                    return GifPreviewPlaybackLayer(account: context.account, reference: file, playbackVisibleAncestorID: key)
                case let .photo(image): return InputContextThumbnailLayer(account: context.account, photo: image)
                case let .sticker(_, file):
                    return InputContextLoomStickerLayer(context: context, file: file, animatesInLiteMode: false, shimmer: .init(circle: false))
                }
            case let .contextResult(_, result, _) where session.widget(for: id, result: result) == nil:
                switch InputContextLoomInlineItem(result) {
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
                  let (id, entry, _) = session.entryAndCell(mediaKey), case let .contextResult(collection, result, _) = entry else { return nil }
            guard let widget = session.widget(for: id, result: result) else { return nil }
            return InputContextLoomWidgetCell(widget: widget, reportedHeight: session.reportedWidgetHeight(collection, result),
                                             viewport: { [weak session] in session?.widgetContentSize(id) },
                                             reported: { [weak session] height in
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

enum InputContextLoomInlineItem {
    case image(TelegramMediaImageRepresentation)
    case fallback(String)
    case gif(TelegramMediaFile?)
    case audio(APSingleWrapper)
    case none

    var isAudio: Bool {
        if case .audio = self { return true }
        return false
    }

    init(_ result: ChatContextResult) {
        let fallback: Self = result.title.flatMap { $0.isEmpty ? nil : .fallback($0) } ?? .none
        switch result {
        case let .externalReference(values):
            if let content = values.content, content.mimeType.hasPrefix("audio") {
                self = .audio(APSingleWrapper(resource: content.resource, name: values.title, performer: values.description, duration: content.duration, id: result.maybeId))
            } else if values.content?.mimeType == "video/mp4" {
                self = .gif(nil)
            } else if let thumbnail = values.thumbnail {
                self = .image(TelegramMediaImageRepresentation(dimensions: PixelDimensions(NSMakeSize(50, 50)), resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
            } else if let url = values.url, let host = URL(string: url)?.host, !host.isEmpty {
                self = .fallback(host)
            } else { self = fallback }
        case let .internalReference(values):
            if let file = values.file, file.isMusic || file.isVoice {
                self = .audio(APSingleWrapper(resource: file.resource, name: values.title, performer: values.description, duration: file.duration, id: result.maybeId, file: file))
            } else if let file = values.file, file.isVideo && file.isAnimated {
                self = .gif(file)
            } else {
                self = (values.image?.representations ?? values.file?.previewRepresentations)?.first.map(Self.image) ?? fallback
            }
        }
    }
}

final class InputContextLoomStickerLayer: LoomHostedLayer {
    let layer = CALayer()
    private let context: any AccountContextProtocol
    private let file: TelegramMediaFile
    private let animatesInLiteMode: Bool
    private let shimmer: InlineStickerItemLayer.Shimmer
    private weak var view: LoomView?
    private weak var element: Element?
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero
    private var visible = false

    var playsMedia: Bool { true }
    let playbackVisibleAncestorID: String? = "suggestions-scroll"

    init(context: any AccountContextProtocol, file: TelegramMediaFile, animatesInLiteMode: Bool,
         shimmer: InlineStickerItemLayer.Shimmer) {
        self.context = context
        self.file = file
        self.animatesInLiteMode = animatesInLiteMode
        self.shimmer = shimmer
    }

    func hosted(in view: NSView?) {
        self.view = view as? LoomView
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        self.element = element
        layer.contentsScale = scale
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        let sticker = InlineStickerItemLayer(account: context.account, file: file, size: size, shimmerColor: shimmer)
        sticker.frame = size.bounds
        sticker.superview = view
        layer.addSublayer(sticker)
        self.sticker = sticker
        setPlayable(visible)
    }

    func setPlayable(_ visible: Bool) {
        self.visible = visible
        guard visible, let view, let window = view.window else { sticker?.isPlayable = false; return }
        guard context.isLite(.stickers) else { sticker?.isPlayable = true; return }
        guard animatesInLiteMode, window.isKeyWindow || !(window is Window), let element else {
            sticker?.isPlayable = false
            return
        }
        let viewport = view.firstScroll().map { view.visibleRect.intersection(view.rect(of: $0)) } ?? view.visibleRect
        sticker?.isPlayable = viewport.intersects(view.rect(of: element))
    }
}

final class InputContextThumbnailLayer: LoomHostedLayer {
    private let image = LoomImageLoad()
    private let account: Account
    private let photo: TelegramMediaImage
    private let thumbnail: TelegramMediaImageRepresentation?
    private let fetch = MetaDisposable()
    private var size: CGSize = .zero, scale: CGFloat = 0

    var layer: CALayer { image.layer }

    init(account: Account, photo: TelegramMediaImage) {
        self.account = account
        self.photo = photo
        thumbnail = nil
    }

    init(account: Account, representation: TelegramMediaImageRepresentation) {
        self.account = account
        thumbnail = representation
        photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    deinit { fetch.dispose() }

    func hosted(in view: NSView?) {
        image.didDisplay = { [weak host = view] image in if let host { LoomScopedImageCache.noteDisplayed(image, in: host) } }
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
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

final class InputContextLoomWidgetCell: LoomNativeControl {
    private let preview: HTMLPassivePreview
    private let viewport: () -> CGSize?
    private var reportedHeight: CGFloat?
    private var displaySize: CGSize = .zero

    var view: NSView { preview.view }

    init?(widget: TelegramMediaWidget, reportedHeight: CGFloat?, viewport: @escaping () -> CGSize?, reported: @escaping (CGFloat) -> Void) {
        self.viewport = viewport
        self.reportedHeight = reportedHeight
        let state = HTMLWidgetStore.preview(widget: widget, locale: appCurrentLanguage.languageCode)
        let appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: false)
        guard let preview = HTMLPassivePreview(state: state, appearance: appearance) else { return nil }
        self.preview = preview
        if widget.height == 0 {
            preview.onContentSizeChanged = { [weak self] size in
                DispatchQueue.main.async {
                    guard let self, size.height.isFinite, self.reportedHeight != size.height else { return }
                    self.reportedHeight = size.height
                    reported(size.height)
                    self.preview.update(displaySize: self.displaySize, viewport: self.viewport())
                }
            }
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        displaySize = element.frame.size
        preview.update(displaySize: displaySize, viewport: viewport())
    }

    func frame(for rect: CGRect) -> CGRect { CGRect(origin: rect.origin, size: displaySize) }
}

final class InputContextLoomPressPreview: QuickPreviewSource {
    private weak var view: LoomView?
    private weak var session: InputContextLoomMedia?

    init(view: LoomView, session: InputContextLoomMedia) {
        self.view = view
        self.session = session
    }

    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget? {
        guard let view, let session else { return nil }
        let location = view.convert(point, from: nil)
        guard let viewport = session.mediaViewport, viewport.contains(location) else { return nil }

        func media(in element: Element) -> String? {
            if element.kind == .media, InputContextLoomMedia.key(element.style.image) != nil, view.rect(of: element).contains(location) {
                return element.style.image
            }
            return element.children.lazy.compactMap(media).first
        }

        guard let name = media(in: view.runtime.root), let key = InputContextLoomMedia.key(name) else { return nil }
        return session.preview(key)
    }
}
