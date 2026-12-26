import Foundation
import ChatCore
import ChatCompactRows
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
import TelegramTheme

public final class ChatLoomAttachmentPreview {
    private enum Presentation {
        case ready
        case blank(Document?)
    }

    private static let source = LoomScreenSource.bundled(id: ChatLoomMediaView.documentId, bundle: .module)
    private static let document = try? source.bundledDocument()
    private static let blankDocument = Document(nodes: [.init(kind: .spacer)])
    static let identifier = "chat.attachment.preview"
    private static let key = 0
    private static var nextStableId: UInt32 = 1

    public let view: LoomView
    private let owner: ChatLoomDrawnRows
    private let context: any AccountContextProtocol
    private let stableId: UInt32
    private let artwork: ChatLoomMediaArtwork
    private var presentation: Presentation
    private var parameters: ChatMediaLayoutParameters?
    private var spoiler = false
    private var size: NSSize = .zero
    private var themeIdentity: Int?
    private var revision = 0
    private var lease: DrawnRowLease?
    public private(set) var media: Media?
    private var kind: ChatLoomMediaView.Kind = .none
    private let archive = MetaDisposable()
    private var archived: (id: MediaResourceId, bytes: Int64?)?

    convenience init?(context: any AccountContextProtocol, allowsBlank: Bool = false) {
        self.init(context: context, document: Self.document, allowsBlank: allowsBlank)
    }

    public static func forSender(context: any AccountContextProtocol, kind: ChatLoomMediaView.Kind) -> ChatLoomAttachmentPreview? {
        ChatLoomAttachmentPreview(context: context, allowsBlank: kind == .visual)
    }

    init?(context: any AccountContextProtocol, document: Document?, allowsBlank: Bool) {
        let provider = context as? LoomUIContextProviding
        let uiContext = Self.presentationContext(context)
        let initialDocument = uiContext == nil ? nil : document
        guard initialDocument != nil || allowsBlank else { return nil }
        let owner = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        self.owner = owner
        self.context = context
        presentation = initialDocument == nil ? .blank(document) : .ready
        stableId = Self.nextStableId
        Self.nextStableId &+= 1
        artwork = ChatLoomMediaArtwork(owner: owner, stableId: stableId, key: Self.key)
        let initialContext = uiContext ?? LoomUIContext(theme: .light, localize: { $0 })
        view = LoomView(document: initialDocument ?? Self.blankDocument,
                        context: Self.withMediaImages(initialContext, owner: owner), frame: .zero,
                        images: owner.imageChain(context: context, base: provider?.loomImages),
                        trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        view.slotName = Self.identifier
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.hitTestRegions = []
        view.pointerTrackingRects = []
        artwork.install(on: view)
        owner.visual.attach(refresh: { [weak self] _ in self?.render() })
        view.onFrameSizeChange = { [weak self] _, size in self?.resize(size) }
        view.onWindowChange = { [weak self] change in
            guard case .attachment(let window) = change, window != nil, let self, self.view.theme.identity != self.themeIdentity else { return }
            self.render()
        }
    }

    deinit {
        archive.dispose()
        if let lease { owner.end(lease) }
    }

    private static func presentationContext(_ account: any AccountContextProtocol) -> LoomUIContext? {
        ChatLoomHistoryList.themeContext(theme) ?? (account as? LoomUIContextProviding)?.loomUI.context
    }

    private static func withMediaImages(_ context: LoomUIContext, owner: ChatLoomDrawnRows) -> LoomUIContext {
        var context = context
        let images = owner.images
        let fallback = context.theme.images
        context.theme.images = { [weak images] name in images?.image(name) ?? ChatLoomDrawnGeneratedImages.image(name) ?? fallback?(name) }
        return context
    }

    public func update(media: Media, size: NSSize, parameters: ChatMediaLayoutParameters?) {
        update(media: media, size: size, parameters: parameters, spoiler: false)
    }

    func update(media: Media, size: NSSize, parameters: ChatMediaLayoutParameters?, spoiler: Bool) {
        self.media = media
        self.spoiler = spoiler
        kind = ChatLoomMediaView.kind(for: media)
        self.size = size
        self.parameters = parameters
        followArchive(media)
        view.performPresentationUpdate {
            view.setFrameSize(size)
            render()
        }
    }

    private func followArchive(_ media: Media) {
        guard let resource = (media as? TelegramMediaFile)?.resource as? LocalFileArchiveMediaResource else {
            archive.set(nil)
            archived = nil
            return
        }
        guard resource.id != archived?.id else { return }
        archived = (resource.id, nil)
        archive.set((archiver.archive(.resource(resource)) |> deliverOnMainQueue).start(next: { [weak self] status in
            guard case let .done(url) = status, let self else { return }
            self.archived?.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
            self.render()
        }))
    }

    func clear() {
        media = nil
        archive.set(nil)
        archived = nil
        kind = .none
        if let lease {
            owner.end(lease)
            self.lease = nil
        }
        artwork.clearStickers()
        view.publish("media", .null)
        view.updateNow()
    }

    var canResizeEditorBlock: Bool {
        guard let media else { return false }
        let isMap = media is TelegramMediaMap
        if case .blank = presentation {
            return kind == .visual && !isMap && !spoiler
        }
        guard view.runtime.handle("resolveEditorResize", [.string(kind.rawValue), .bool(isMap), .bool(spoiler)]) else { return false }
        return view.runtime.value(of: "editorCanResize")?.isTruthy == true
    }

    private func resize(_ size: NSSize) {
        guard media != nil, size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        render()
    }

    private func render() {
        guard let media else { return }
        if case let .blank(document) = presentation {
            guard let document, let uiContext = Self.presentationContext(context) else { return }
            presentation = .ready
            view.update(context: Self.withMediaImages(uiContext, owner: owner), document: document)
        }
        themeIdentity = view.theme.identity
        let previous = lease
        lease = nil
        let value: Value
        switch kind {
        case .visual, .round:
            value = visual(media)
        case .sticker:
            value = (media as? TelegramMediaFile).map { artwork.sticker($0, context: context, size: size) } ?? .null
        case .file, .music, .voice:
            value = (media as? TelegramMediaFile).map {
                artwork.audio($0, kind: kind, context: context, parent: nil, size: size,
                              presentation: .make(theme: theme), runtime: view.runtime, packedBytes: archived?.bytes)
            } ?? .null
        case .none:
            value = .null
        }
        if let previous { owner.end(previous) }
        view.publish("media", value)
        view.updateNow()
    }

    private func visual(_ media: Media) -> Value {
        let messageId = MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Local, id: MessageId.Id(Int32(truncatingIfNeeded: stableId)))
        let parent = Message(media, stableId: stableId, messageId: messageId)
        guard let bubble = ChatLoomVisualBubble.standalone(media, parent: parent, size: size, flags: nil, parameters: cellParameters(media),
                                                           context: context, key: Self.key, store: owner.visual) else { return .null }
        revision += 1
        let next = DrawnRowLease()
        owner.begin(next, key: Self.key, revision: revision, palette: view.theme.identity, candidate: .visual(bubble))
        lease = next
        let drawn = owner.presentation(key: Self.key, revision: revision)
        guard drawn != .null else { return .null }
        return .record(LoomRecord([
            "kind": .string(kind.rawValue), "b": drawn, "w": .double(Double(size.width)), "h": .double(Double(size.height)),
            "a": .list([ChatLoomMediaArtwork.accessibilityFacts(media)]), "amount": parameters?.payAmount.map { .int(Int($0)) } ?? .null
        ]))
    }

    private func cellParameters(_ media: Media) -> ChatMediaLayoutParameters {
        if let map = media as? TelegramMediaMap, let source = parameters as? ChatMediaMapLayoutParameters, source.map.isEqual(to: map) {
            return source
        }
        let result = ChatMediaLayoutParameters(presentation: ChatMediaPresentation.make(theme: theme), media: media,
                                               automaticDownload: parameters?.automaticDownload ?? true,
                                               autoplayMedia: parameters?.autoplayMedia ?? .defaultSettings)
        result.forceSpoiler = spoiler || parameters?.forceSpoiler == true || parameters?.payAmount != nil
        result.isProtected = parameters?.isProtected ?? false
        result.fillContent = parameters?.fillContent
        return result
    }
}
