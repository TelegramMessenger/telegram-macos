import Cocoa
import AudioPlayerCore
import ChatHistoryModel
import HTMLBubbles
import InlineMediaGrid
import InlineStickerLayer
import Localization
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

enum InputContextLoomMedia {
    static let prefix = "inputContextMedia:"

    static func name(_ key: String, revision: Int = 0) -> String {
        prefix + key + "@" + String(revision)
    }

    static func widgetName(_ key: String, revision: Int = 0) -> String {
        prefix + key + "@widget." + String(revision)
    }

    static func key(_ name: String) -> String? {
        guard name.hasPrefix(prefix) else { return nil }
        return name.dropFirst(prefix.count).split(separator: "@", maxSplits: 1).first.map(String.init)
    }

    static let cluePrefix = "inputContextClue:"

    static func clueFile(_ file: TelegramMediaFile) -> String {
        String(file.fileId.namespace) + "_" + String(file.fileId.id)
    }

    static func clueName(_ key: String, file: TelegramMediaFile) -> String {
        cluePrefix + key + "@" + clueFile(file)
    }

    static func clue(_ name: String) -> (key: String, file: String)? {
        guard name.hasPrefix(cluePrefix) else { return nil }
        let parts = name.dropFirst(cluePrefix.count).split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    static func factory(session: InputContextLoomSession, context: any AccountContextProtocol) -> LoomNativeControlFactory {
        return { [weak session] element, _ in
            guard let session, let mediaKey = Self.key(element.style.image),
                  let (id, entry, cell) = session.entryAndCell(mediaKey) else { return nil }
            let control: LoomNativeControl?
            switch entry {
            case let .sticker(row, _):
                guard let cell, row.results.indices.contains(cell) else { return nil }
                control = InputContextLoomStickerCell(context: context, file: row.results[cell].file,
                                                      animatesInLiteMode: session.stickerSuggestionsAnimateInLiteMode)
            case let .contextMediaResult(_, _, row, _):
                guard let cell, row.entries.indices.contains(cell) else { return nil }
                control = InputContextLoomGridCell(context: context, entry: row.entries[cell])
            case let .contextResult(collection, result, _):
                if let widget = session.widget(for: id, result: result) {
                    control = InputContextLoomWidgetCell(widget: widget, reportedHeight: session.reportedWidgetHeight(collection, result),
                                                         reported: { [weak session] height in
                        session?.widgetReported(mediaKey, expectedResult: result, height: height)
                    })
                } else {
                    control = InputContextLoomThumbCell(context: context, item: InputContextLoomInlineItem(result, account: context.account), chatInteraction: session.interaction)
                }
            default:
                control = nil
            }
            if let control { session.track(control.view, key: mediaKey) }
            return control
        }
    }

    static func previewMedia(_ file: TelegramMediaFile, anchor: NSView?) -> (QuickPreviewMedia, NSView?) {
        let reference = file.stickerReference.map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? FileMediaReference.standalone(media: file)
        if file.isVideoSticker && !file.isWebm {
            return (.file(reference, GifPreviewModalView.self), anchor)
        } else if file.isAnimatedSticker || file.isWebm {
            return (.file(reference, AnimatedStickerPreviewModalView.self), anchor)
        }
        return (.file(reference, StickerPreviewModalView.self), anchor)
    }
}

struct InputContextLoomInlineItem {
    enum Thumb {
        case image(Signal<ImageDataTransformation, NoError>, TransformImageArguments)
        case cap(CGImage)
        case gif(TelegramMediaFile?)
        case audio(APSingleWrapper, TelegramMediaResource?)
        case none
    }

    let thumb: Thumb

    var isAudio: Bool {
        if case .audio = thumb { return true }
        return false
    }

    init(_ result: ChatContextResult, account: Account? = nil) {
        var representation: TelegramMediaImageRepresentation?
        var iconText: NSAttributedString?
        var audio: (APSingleWrapper, TelegramMediaResource?)?
        var gif = false
        var file: TelegramMediaFile?
        switch result {
        case let .externalReference(values):
            if let thumbnail = values.thumbnail {
                representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(NSMakeSize(50, 50)), resource: thumbnail.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            }
            if let content = values.content {
                if content.mimeType.hasPrefix("audio") {
                    audio = (APSingleWrapper(resource: content.resource, name: values.title, performer: values.description, duration: content.duration, id: result.maybeId), nil)
                } else if content.mimeType == "video/mp4" {
                    gif = true
                }
            }
            if let url = values.url, let parsed = URL(string: url), let host = parsed.host, !host.isEmpty {
                iconText = .initialize(string: host[..<host.index(after: host.startIndex)].uppercased(), color: .white, font: .medium(25.0))
            }
        case let .internalReference(values):
            if let value = values.file {
                file = value
                if value.isMusic || value.isVoice {
                    audio = (APSingleWrapper(resource: value.resource, name: values.title, performer: values.description, duration: value.duration, id: result.maybeId, file: value), value.resource)
                } else if value.isVideo && value.isAnimated {
                    gif = true
                }
            }
            if let image = values.image {
                representation = firstImageRepresentation(image.representations)
            } else if let file {
                representation = firstImageRepresentation(file.previewRepresentations)
            }
        }

        var image: (Signal<ImageDataTransformation, NoError>, TransformImageArguments)?
        if let representation {
            if let account {
                let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 0), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let signal = chatWebpageSnippetPhoto(account: account, imageReference: ImageMediaReference.standalone(media: media), scale: System.backingScale, small: true)
                let size = representation.dimensions.size.aspectFilled(CGSize(width: 50, height: 50))
                let corners = ImageCorners(topLeft: .Corner(2.0), topRight: .Corner(2.0), bottomLeft: .Corner(2.0), bottomRight: .Corner(2.0))
                image = (signal, TransformImageArguments(corners: corners, imageSize: size, boundingSize: NSMakeSize(50, 50), intrinsicInsets: NSEdgeInsets()))
            }
            iconText = nil
        } else if iconText == nil, let title = result.title, !title.isEmpty {
            iconText = .initialize(string: title[..<title.index(after: title.startIndex)].uppercased(), color: .white, font: .medium(25.0))
        }

        if let audio {
            thumb = .audio(audio.0, audio.1)
        } else if gif {
            thumb = .gif(file)
        } else if let image {
            thumb = .image(image.0, image.1)
        } else if let iconText, let cap = capIcon(for: iconText) {
            thumb = .cap(cap)
        } else {
            thumb = .none
        }
    }
}

private final class InputContextLoomPassView: NSView {
    var onWindow: (() -> Void)?
    var onSuperview: (() -> Void)?
    var passes = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        passes ? nil : super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        onSuperview?()
    }
}

final class InputContextLoomStickerCell: NSObject, LoomNativeControl {
    static let shimmer = InlineStickerItemLayer.Shimmer(circle: false, blankCornerRadius: 10)

    private let host = InputContextLoomPassView(frame: .zero)
    private let context: any AccountContextProtocol
    private let file: TelegramMediaFile
    private let animatesInLiteMode: Bool
    private var sticker: InlineStickerItemLayer?
    private var size: NSSize = .zero
    private lazy var keyObserver = WindowKeyObserver { [weak self] in self?.updatePlayback() }

    var view: NSView { host }

    init(context: any AccountContextProtocol, file: TelegramMediaFile, animatesInLiteMode: Bool) {
        self.context = context
        self.file = file
        self.animatesInLiteMode = animatesInLiteMode
        super.init()
        host.wantsLayer = true
        host.onWindow = { [weak self] in self?.updatePlaybackObservers() }
        if animatesInLiteMode {
            host.onSuperview = host.onWindow
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func updatePlaybackObservers() {
        if animatesInLiteMode {
            keyObserver.observe(host.window)
            let center = NotificationCenter.default
            let frameChange = NSView.frameDidChangeNotification
            center.removeObserver(self, name: frameChange, object: nil)
            if host.window != nil {
                for view in [host, host.superview, host.superview?.superview].compactMap({ $0 }) {
                    center.addObserver(self, selector: #selector(updatePlayback), name: frameChange, object: view)
                }
            }
        }
        updatePlayback()
    }

    @objc private func updatePlayback() {
        guard let window = host.window else {
            sticker?.isPlayable = false
            return
        }
        if context.isLite(.stickers) {
            sticker?.isPlayable = animatesInLiteMode && (window.isKeyWindow || !(window is Window))
                && host.visibleRect.intersects(host.bounds)
        } else {
            sticker?.isPlayable = true
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        sticker?.removeFromSuperlayer()
        let layer = InlineStickerItemLayer(account: context.account, file: file, size: size, shimmerColor: Self.shimmer)
        layer.superview = host
        layer.frame = size.bounds
        host.layer?.addSublayer(layer)
        sticker = layer
        updatePlayback()
    }
}

final class InputContextLoomGridCell: LoomNativeControl {
    private let host = InputContextLoomPassView(frame: .zero)
    private let context: any AccountContextProtocol
    private let entry: InputMediaContextEntry
    private var content: NSView?
    private var sticker: InlineStickerItemLayer?
    private var size: NSSize = .zero
    private let fetch = MetaDisposable()

    var view: NSView { host }

    init(context: any AccountContextProtocol, entry: InputMediaContextEntry) {
        self.context = context
        self.entry = entry
        host.wantsLayer = true
        host.onWindow = { [weak self] in self?.updatePlayback() }
    }

    deinit {
        fetch.dispose()
    }

    private func updatePlayback() {
        sticker?.isPlayable = host.window != nil && !context.isLite(.stickers)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        content?.removeFromSuperview()
        content = nil
        sticker?.removeFromSuperlayer()
        sticker = nil
        switch entry {
        case let .gif(_, file):
            let view = GIFContainerView()
            view.userInteractionEnabled = false
            view.background = .clear
            view.update(with: file, size: size, viewSize: size, context: context)
            view.frame = size.bounds
            host.addSubview(view)
            content = view
        case let .sticker(_, file):
            let layer = InlineStickerItemLayer(account: context.account, file: file, size: size)
            layer.superview = host
            layer.frame = size.bounds
            host.layer?.addSublayer(layer)
            sticker = layer
            updatePlayback()
        case let .photo(data):
            let view = TransformImageView(frame: size.bounds)
            let scale = host.window?.backingScaleFactor ?? System.backingScale
            let displayed = data.representationForDisplayAtSize(.init(size))?.dimensions.size ?? size
            let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: displayed, boundingSize: size, intrinsicInsets: NSEdgeInsets())
            view.setSignal(signal: cachedMedia(media: data, arguments: arguments, scale: scale), clearInstantly: true)
            if !view.isFullyLoaded {
                view.setSignal(chatWebpageSnippetPhoto(account: context.account, imageReference: ImageMediaReference.standalone(media: data), scale: scale, small: false), clearInstantly: true, cacheImage: { result in
                    cacheMedia(result, media: data, arguments: arguments, scale: System.backingScale)
                })
            }
            fetch.set(chatMessagePhotoInteractiveFetched(account: context.account, imageReference: ImageMediaReference.standalone(media: data)).start())
            view.set(arguments: arguments)
            host.addSubview(view)
            content = view
        }
    }
}

final class InputContextLoomThumbCell: NSObject, LoomNativeControl, APDelegate {
    private let host = InputContextLoomPassView(frame: .zero)
    private let context: any AccountContextProtocol
    private let item: InputContextLoomInlineItem
    private weak var chatInteraction: ChatInteraction?
    private var content: NSView?
    private var progress: RadialProgressView?
    private var size: NSSize = .zero
    private let statusDisposable = MetaDisposable()
    private var fetchStatus: MediaResourceStatus?

    var view: NSView { host }

    init(context: any AccountContextProtocol, item: InputContextLoomInlineItem, chatInteraction: ChatInteraction?) {
        self.context = context
        self.item = item
        self.chatInteraction = chatInteraction
        super.init()
        host.wantsLayer = true
        if case let .audio(_, resource) = item.thumb {
            let progress = RadialProgressView()
            progress.state = .Icon(image: theme.icons.chatMusicPlay)
            progress.setAccessibilityLabel(L.voiceOver.commonPlay)
            progress.fetchControls = FetchControls(fetch: { [weak self] in
                self?.checkOperation()
            })
            host.addSubview(progress)
            host.passes = false
            self.progress = progress
            if let resource {
                statusDisposable.set((context.account.postbox.mediaBox.resourceStatus(resource) |> deliverOnMainQueue).start(next: { [weak self] status in
                    guard let self else { return }
                    let animated = self.fetchStatus != nil
                    self.fetchStatus = status
                    self.checkState(animated: animated)
                }))
            }
            checkState()
        }
    }

    deinit {
        statusDisposable.dispose()
        ChatInputUIHooks.shared.getAudioPlayer(context)?.remove(listener: self)
    }

    private func checkOperation() {
        guard case let .audio(wrapper, _) = item.thumb, let status = fetchStatus else { return }
        switch status {
        case .Fetching, .Paused:
            break
        case .Local, .Remote:
            if let controller = ChatInputUIHooks.shared.getAudioPlayer(context), controller.playOrPause(wrapper) {
            } else {
                let controller = APSingleResourceController(context: context, wrapper: wrapper, streamable: false)
                controller.add(listener: self)
                chatInteraction?.inlineAudioPlayer(controller)
                controller.start()
            }
        }
    }

    private func checkState(animated: Bool = false) {
        guard let progress, case let .audio(wrapper, _) = item.thumb else { return }
        progress.theme = RadialProgressTheme(backgroundColor: theme.colors.accent, foregroundColor: theme.colors.underSelectedColor, icon: theme.icons.chatMusicPlay, iconInset: NSEdgeInsets(left: 1))
        switch fetchStatus {
        case let .Fetching(_, value), let .Paused(value):
            progress.setState(.Fetching(progress: value, force: false), animated: animated)
            progress.setAccessibilityLabel(L.voiceOver.commonLoading)
        default:
            if let controller = ChatInputUIHooks.shared.getAudioPlayer(context), let song = controller.currentSong,
               song.entry.isEqual(to: wrapper), case .playing = song.state {
                progress.setState(.Icon(image: theme.icons.chatMusicPause), animated: animated)
                progress.setAccessibilityLabel(L.voiceOver.commonPause)
            } else {
                progress.setState(.Icon(image: theme.icons.chatMusicPlay), animated: animated)
                progress.setAccessibilityLabel(L.voiceOver.commonPlay)
            }
        }
    }

    func songDidChanged(song: APSongItem, for controller: APController, animated: Bool) { checkState() }
    func songDidChangedState(song: APSongItem, for controller: APController, animated: Bool) { checkState() }
    func songDidStartPlaying(song: APSongItem, for controller: APController, animated: Bool) { checkState() }
    func songDidStopPlaying(song: APSongItem, for controller: APController, animated: Bool) { checkState() }
    func playerDidChangedTimebase(song: APSongItem, for controller: APController, animated: Bool) { checkState() }
    func audioDidCompleteQueue(for controller: APController, animated: Bool) { checkState() }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        let first = self.size == .zero
        self.size = size
        if let progress {
            progress.frame = size.bounds
            return
        }
        guard first else {
            content?.frame = size.bounds
            return
        }
        switch item.thumb {
        case let .image(signal, arguments):
            let view = TransformImageView(frame: size.bounds)
            view.set(arguments: arguments)
            view.setSignal(signal)
            host.addSubview(view)
            content = view
        case let .cap(image):
            let view = TransformImageView(frame: size.bounds)
            view.layer?.contents = image
            host.addSubview(view)
            content = view
        case let .gif(file):
            let view = GIFContainerView()
            view.userInteractionEnabled = false
            if let file {
                view.update(with: FileMediaReference.standalone(media: file), size: size, viewSize: size, context: context)
            }
            view.frame = size.bounds
            host.addSubview(view)
            content = view
        case .audio, .none:
            break
        }
    }
}

final class InputContextLoomWidgetCell: LoomNativeControl {
    private let host = InputContextLoomPassView(frame: .zero)
    private let container = View(frame: .zero)
    private let preview = HTMLBubbleView(frame: .zero)
    private let widget: TelegramMediaWidget
    private let state: HTMLBubbleState
    private let appearance: HTMLBubbleAppearance
    private let reported: (CGFloat) -> Void
    private var reportedHeight: CGFloat?
    private var size: NSSize = .zero

    var view: NSView { host }

    init(widget: TelegramMediaWidget, reportedHeight: CGFloat? = nil, reported: @escaping (CGFloat) -> Void) {
        self.widget = widget
        self.reportedHeight = reportedHeight
        self.reported = reported
        state = HTMLWidgetStore.preview(widget: widget, locale: appCurrentLanguage.languageCode)
        appearance = HTMLBubbleStyle.appearance(theme: theme, incoming: false)
        host.addSubview(container)
        container.addSubview(preview)
        preview.onContentChanged = { [weak self] size, _ in
            DispatchQueue.main.async {
                guard let self, self.widget.height == 0, self.reportedHeight != size.height else { return }
                self.reportedHeight = size.height
                self.reported(size.height)
            }
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        guard size != self.size, size.width > 0, size.height > 0 else { return }
        self.size = size
        let probe = HTMLWidgetPreviewLayout(width: widget.width, height: widget.height, availableWidth: 450, reportedHeight: reportedHeight)
        let scale = probe.contentSize.height > 0 ? probe.displaySize.height / probe.contentSize.height : 1
        let content = CGSize(width: size.width / max(scale, 0.0001), height: probe.contentSize.height)
        container.frame = size.bounds
        container.setBoundsSize(content)
        preview.frame = CGRect(origin: .zero, size: content)
        preview.update(state: state, appearance: appearance, maxWidth: content.width, rendering: nil)
    }
}

final class InputContextLoomPressPreview: ModalPreviewProtocol {
    private weak var view: LoomView?
    private weak var session: InputContextLoomSession?

    init(view: LoomView, session: InputContextLoomSession) {
        self.view = view
        self.session = session
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let view, let session else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }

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
