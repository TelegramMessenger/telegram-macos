import Foundation
import ChatCore
import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramMediaResources
import TelegramTheme

public final class ChatLoomAttachmentPreview {
    private static let blankDocument = Document(nodes: [.init(kind: .spacer)])
    static let identifier = "chat.attachment.preview"

    public let view: LoomView
    private let owner: ChatLoomDrawnRows
    private let context: any AccountContextProtocol
    private let artwork: ChatLoomMediaArtwork
    private let document: Document?
    private var isBlank: Bool
    private var parameters: ChatMediaLayoutParameters?
    private var spoiler = false
    private var size: NSSize = .zero
    public private(set) var media: EngineRawMedia?
    private var kind: ChatLoomMediaView.Kind = .none
    private let archive = MetaDisposable()
    private var archived: (id: EngineRawMediaResourceId, bytes: Int64?)?

    convenience init?(context: any AccountContextProtocol, allowsBlank: Bool = false) {
        self.init(context: context, document: ChatLoomMediaView.document, allowsBlank: allowsBlank)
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
        self.document = document
        isBlank = initialDocument == nil
        artwork = ChatLoomMediaArtwork(owner: owner)
        let initialContext = uiContext ?? LoomUIContext(theme: .light, localize: { $0 })
        view = LoomView(document: initialDocument ?? Self.blankDocument,
                        context: ChatLoomMediaArtwork.imageContext(initialContext, images: owner.images), frame: .zero,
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
            guard case .attachment(let window) = change, window != nil, let self, self.view.theme.identity != self.artwork.themeIdentity else { return }
            self.render()
        }
    }

    deinit {
        archive.dispose()
    }

    private static func presentationContext(_ account: any AccountContextProtocol) -> LoomUIContext? {
        ChatLoomHistoryList.themeContext(theme) ?? (account as? LoomUIContextProviding)?.loomUI.context
    }

    public func update(media: EngineRawMedia, size: NSSize, parameters: ChatMediaLayoutParameters?) {
        update(media: media, size: size, parameters: parameters, spoiler: false)
    }

    func update(media: EngineRawMedia, size: NSSize, parameters: ChatMediaLayoutParameters?, spoiler: Bool) {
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

    private func followArchive(_ media: EngineRawMedia) {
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
        artwork.clear(on: view)
    }

    var canResizeEditorBlock: Bool {
        guard let media else { return false }
        let isMap = media is TelegramMediaMap
        if isBlank {
            return kind == .visual && !isMap && !spoiler
        }
        guard view.dispatch("resolveEditorResize", [.string(kind.rawValue), .bool(isMap), .bool(spoiler)]) else { return false }
        return view.value(of: "editorCanResize")?.isTruthy == true
    }

    private func resize(_ size: NSSize) {
        guard media != nil, size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        render()
    }

    private func render() {
        guard let media else { return }
        if isBlank {
            guard let document, let uiContext = Self.presentationContext(context) else { return }
            isBlank = false
            view.update(context: ChatLoomMediaArtwork.imageContext(uiContext, images: owner.images), document: document)
        }
        artwork.render(.init(media: media, kind: kind, context: context, size: size, parameters: parameters,
                             spoiler: spoiler, payAmount: parameters?.payAmount, packedBytes: archived?.bytes, passiveMusic: true), on: view)
    }
}
