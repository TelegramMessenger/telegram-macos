import PlatformServices
import ChatCore
import ChatMessageContent
import InputDataUI
import LoomCore
import LoomUI
import FoundationUtils; import Colors
import TelegramContext
import TelegramCore
import TelegramMedia; import OnDeviceSpeech
import TelegramMediaImages; import TelegramMediaResources
import TelegramTheme

public final class ChatLoomMediaView: ChatMediaHostView {
    public enum Kind: String {
        case none
        case visual
        case round
        case sticker
        case file
        case music
        case voice
    }

    public static let documentId = "chat.media.preview"
    public static let stickerPrefix = "chatmediapreview.sticker:"
    private static let source = LoomScreenSource.bundled(id: documentId, bundle: .module)
    static let document = try? source.bundledDocument()

    private let owner: ChatLoomDrawnRows
    public let view: LoomView
    private var installed = false
    private var request: ChatLoomMediaArtwork.RenderInput?
    private lazy var artwork = ChatLoomMediaArtwork(owner: owner)

    public var kind: Kind { request?.kind ?? .none }
    public var media: EngineRawMedia? { request?.media }
    public var parent: EngineRawMessage? { request?.parent }

    public init?(frame frameRect: NSRect) {
        let owner = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
        guard let view = Self.makeLoom(frame: frameRect, owner: owner) else { return nil }
        self.owner = owner
        self.view = view
        owner.visual.attach(refresh: { [weak self] _ in
            self?.render()
        })
        view.onFrameSizeChange = { [weak self] _, size in
            guard size.width > 0, size.height > 0 else { return }
            self?.resize(size)
        }
        view.onWindowChange = { [weak self] change in
            guard let self, case .attachment(let window) = change, window != nil, request != nil, view.theme.identity != artwork.themeIdentity else { return }
            render()
        }
    }

    public static func kind(for media: EngineRawMedia, isFile: Bool = false) -> Kind {
        if isFile, media is TelegramMediaFile { return .file }
        switch ChatLayoutUtils.contentKind(for: media) {
        case .interactive, .map: return .visual
        case .instantVideo: return .round
        case .voice: return .voice
        case .music: return .music
        case .file: return .file
        case .sticker: return .sticker
        case .unsupported: return .none
        }
    }

    public func update(with media: EngineMedia, size: NSSize, context: any AccountContextProtocol, parent: EngineMessage? = nil,
                       parameters: ChatMediaLayoutParameters? = nil, spoiler: Bool = false, payAmount: Int64? = nil,
                       squareCorners: Bool = false, isFile: Bool = false) {
        let media = media._asMedia()
        request = .init(media: media, kind: Self.kind(for: media, isFile: isFile), context: context, parent: parent?._asMessage(),
                        size: size, parameters: parameters, spoiler: spoiler, payAmount: payAmount ?? parameters?.payAmount,
                        squareCorners: squareCorners)
        render()
    }

    public func resize(_ size: NSSize) {
        guard let request, request.size != size else { return }
        self.request?.size = size
        render()
    }

    public func clear() {
        request = nil
        artwork.clear(on: view)
    }

    private static func makeLoom(frame: NSRect, owner: ChatLoomDrawnRows) -> LoomView? {
        guard let document = Self.document else { return nil }
        let base = ChatLoomHistoryList.themeContext(theme) ?? LoomUIContext(theme: theme.colors.isDark ? .dark : .light, localize: { $0 })
        let view = LoomView(document: document, context: ChatLoomMediaArtwork.imageContext(base, images: owner.images), frame: frame,
                            trust: .app, startsSources: false, rendersInitially: false, hostTextRegistry: owner.registry)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.passesThroughUnpainted = true
        view.allowsHitTest = { _ in false }
        return view
    }

    private func install(context: any AccountContextProtocol) -> Bool {
        guard !installed else { return true }
        let provider = context as? LoomUIContextProviding
        if ChatLoomHistoryList.themeContext(theme) == nil {
            guard let base = provider?.loomUI.context else { return false }
            view.theme = ChatLoomMediaArtwork.imageContext(base, images: owner.images).theme
        }
        installed = true
        view.images = owner.imageChain(context: context, base: provider?.loomImages)
        artwork.install(on: view)
        return true
    }

    private func render() {
        guard let request, install(context: request.context) else { return }
        artwork.render(request, on: view)
    }

}

final class ChatLoomMediaArtwork {
    struct RenderInput {
        let media: EngineRawMedia
        let kind: ChatLoomMediaView.Kind
        let context: any AccountContextProtocol
        var parent: EngineRawMessage? = nil
        var size: CGSize
        let parameters: ChatMediaLayoutParameters?
        let spoiler: Bool
        var payAmount: Int64? = nil
        var squareCorners = false
        var packedBytes: Int64? = nil
        var passiveMusic = false
    }

    private static var nextStableId: UInt32 = 1

    private let owner: ChatLoomDrawnRows
    private let stableId: UInt32
    private let key = 0
    private var lease: DrawnRowLease?
    private var revision = 0
    private var stickerLayers: [String: ChatLoomDrawnFileStickerLayer] = [:]
    private var waveform: (id: EngineMedia.Id, value: AudioWaveform?)?
    var themeIdentity: Int?

    init(owner: ChatLoomDrawnRows) {
        self.owner = owner
        stableId = Self.nextStableId
        Self.nextStableId &+= 1
    }

    deinit {
        if let lease { owner.end(lease) }
    }

    static func imageContext(_ base: LoomUIContext, images: ChatLoomBubbleImages) -> LoomUIContext {
        var context = base
        let fallback = context.theme.images
        context.theme.images = { [weak images] name in images?.image(name) ?? ChatLoomDrawnGeneratedImages.image(name) ?? fallback?(name) }
        return context
    }

    func install(on view: LoomView) {
        view.hostedLayerFilter = { $0.style.image.hasPrefix(ChatLoomMediaView.stickerPrefix) }
        view.hostedLayers = { [weak self] in self?.stickerLayers[$0.style.image] }
        owner.installHostedLayers(on: view)
    }

    func clear(on view: LoomView) {
        if let lease {
            owner.end(lease)
            self.lease = nil
        }
        stickerLayers.removeAll()
        view.publish("media", .null)
        view.updateNow()
    }

    func render(_ input: RenderInput, on view: LoomView) {
        themeIdentity = view.theme.identity
        revision += 1
        let previous = lease
        lease = nil
        let presentation = ChatMediaPresentation.make(theme: theme)
        let value: Value
        switch input.kind {
        case .visual, .round:
            value = visual(input, presentation: presentation, palette: view.theme.identity)
        case .sticker:
            value = (input.media as? TelegramMediaFile).map { sticker($0, context: input.context, size: input.size) } ?? .null
        case .file, .music, .voice:
            value = (input.media as? TelegramMediaFile).map {
                audio($0, kind: input.kind, context: input.context, parent: input.parent, size: input.size,
                      presentation: presentation, page: view, packedBytes: input.packedBytes, passiveMusic: input.passiveMusic)
            } ?? .null
        case .none:
            value = .null
        }
        if let previous { owner.end(previous) }
        view.publish("media", value)
        view.updateNow()
    }

    private func synthesizedParent(_ media: EngineRawMedia) -> EngineRawMessage {
        let id = EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: Namespaces.Message.Local, id: EngineMessage.Id.Id(Int32(truncatingIfNeeded: stableId)))
        return EngineRawMessage(media, stableId: stableId, messageId: id)
    }

    private func cellParameters(_ input: RenderInput, presentation: ChatMediaPresentation) -> ChatMediaLayoutParameters {
        if let map = input.media as? TelegramMediaMap, let source = input.parameters as? ChatMediaMapLayoutParameters, source.map.isEqual(to: map) {
            return source
        }
        let source = input.parameters
        let result = ChatMediaLayoutParameters(presentation: presentation, media: input.media,
                                               automaticDownload: source?.automaticDownload ?? true,
                                               autoplayMedia: source?.autoplayMedia ?? .defaultSettings)
        result.forceSpoiler = input.spoiler || source?.forceSpoiler == true || input.payAmount != nil
        result.isProtected = source?.isProtected ?? false
        result.fillContent = source?.fillContent
        if input.squareCorners {
            result.bubbleCorners = { LoomImageOptions() }
        }
        return result
    }

    private func visual(_ input: RenderInput, presentation: ChatMediaPresentation, palette: Int) -> Value {
        let flags: PlatformCorners? = input.squareCorners ? .all : nil
        guard let bubble = ChatLoomVisualBubble.standalone(input.media, parent: input.parent ?? synthesizedParent(input.media), size: input.size,
                                                           flags: flags, parameters: cellParameters(input, presentation: presentation),
                                                           context: input.context, key: key, store: owner.visual) else { return .null }
        let next = DrawnRowLease()
        owner.begin(next, key: key, revision: revision, palette: palette, candidate: .visual(bubble))
        lease = next
        let drawn = owner.presentation(key: key, revision: revision)
        guard drawn != .null else { return .null }
        return .record(LoomRecord([
            "kind": .string(input.kind.rawValue), "b": drawn, "w": .double(Double(input.size.width)), "h": .double(Double(input.size.height)),
            "a": .list([Self.accessibilityFacts(input.media)]), "amount": input.payAmount.map { .int(Int($0)) } ?? .null
        ]))
    }

    static func accessibilityFacts(_ media: EngineRawMedia) -> Value {
        let file = media as? TelegramMediaFile
        return .record(LoomRecord([
            "photo": .bool(media is TelegramMediaImage), "video": .bool(file?.isVideo == true),
            "voice": .bool(file?.isVoice == true), "music": .bool(file?.isMusic == true),
            "sticker": .bool(file?.isSticker == true), "animatedSticker": .bool(file?.isAnimatedSticker == true),
            "name": file?.fileName.map(Value.string) ?? .null
        ]))
    }

    func sticker(_ file: TelegramMediaFile, context: any AccountContextProtocol, size: CGSize) -> Value {
        let source = ChatLoomMediaView.stickerPrefix + "\(stableId)/\(file.fileId.namespace)_\(file.fileId.id)"
        if stickerLayers[source] == nil {
            stickerLayers = [source: ChatLoomDrawnFileStickerLayer(resolve: { (file, context) })]
        }
        let frame = ChatLoomDrawnFileStickerLayer.fittedFrame(file, in: size)
        return .record(LoomRecord([
            "kind": .string(ChatLoomMediaView.Kind.sticker.rawValue), "s": .string(source),
            "w": .double(Double(frame.maxX + frame.minX)), "h": .double(Double(frame.maxY + frame.minY)),
            "a": .list([Self.accessibilityFacts(file)])
        ]))
    }

    func audio(_ file: TelegramMediaFile, kind: ChatLoomMediaView.Kind, context: any AccountContextProtocol, parent: EngineRawMessage?, size: CGSize,
               presentation: ChatMediaPresentation, page: LoomView, packedBytes: Int64? = nil, passiveMusic: Bool = false) -> Value {
        let color = ChatLoomTextBubble.color
        let rendered = (file.resource as? LocalFileVideoMediaResource).map { PendingVideoRenders.shared.bytes(of: $0.path) }
        var fields: [String: Value] = [
            "kind": .string(kind.rawValue), "w": .double(Double(size.width)), "h": .double(Double(size.height)),
            "bg": .string(color(presentation.activityBackground)), "fg": .string(color(presentation.activityForeground)),
            "cut": .bool(presentation.cutsOut),
            "tc": .string(color(presentation.text)), "gc": .string(color(presentation.grayText)),
            "tr": .double(Double(CGFloat.cornerRadius)),
            "duration": .int((file.duration ?? 0).wholeSeconds), "size": .int(Int(file.size ?? file.resource.size ?? rendered ?? packedBytes ?? 0)),
            "a": .list([Self.accessibilityFacts(file)]), "name": file.fileName.map(Value.string) ?? .null
        ]
        let icons = owner.images
        switch kind {
        case .file:
            fields["icon"] = .string(icons.admit([presentation.fileThumb])?.first ?? "")
            if !file.previewRepresentations.isEmpty, let thumb = thumbName(file, context: context, parent: parent) {
                fields["thumb"] = .string(thumb)
            }
        case .music:
            let (title, performer) = file.musicText
            (fields["trackTitle"], fields["performer"]) = (.string(title), .string(performer))
            let icon = passiveMusic ? presentation.presentation.icons[.chatMusicPlaceholder] : presentation.playThumb
            fields["icon"] = .string(icons.admit([icon])?.first ?? "")
        default:
            fields["icon"] = .string(icons.admit([presentation.playThumb])?.first ?? "")
            fields["waveColor"] = .string(color(presentation.waveformBackground))
            if page.dispatch("measureWaveform", [.double(Double(size.width))]),
               let width = page.value(of: "waveWidth")?.asDouble, width > 0 {
                let peaks = ChatLoomDrawnWebpageMedia.waveformPeaks(voiceWaveform(file), width: CGFloat(width))
                fields["peaks"] = peaks.map { .list($0.map { .double(Double($0)) }) } ?? .null
            }
        }
        return .record(LoomRecord(fields))
    }

    private func voiceWaveform(_ file: TelegramMediaFile) -> AudioWaveform? {
        if let waveform, waveform.id == file.fileId { return waveform.value }
        let value = file.voiceWaveform
        waveform = (file.fileId, value)
        return value
    }

    private func thumbName(_ file: TelegramMediaFile, context: any AccountContextProtocol, parent: EngineRawMessage?) -> String? {
        let side: CGFloat = 70
        let dimensions = file.previewRepresentations.last?.dimensions.size ?? NSMakeSize(side, side)
        let box = NSMakeSize(side, side)
        let arguments = TransformImageArguments(corners: LoomImageOptions(radius: .cornerRadius), imageSize: dimensions.aspectFilled(box), boundingSize: box)
        let name = ChatLoomVisualStore.prefix + [owner.visual.scope, "thumb", "\(stableId)", "\(file.fileId.namespace)_\(file.fileId.id)",
                                                "\(Double(side))x\(Double(side))"].joined(separator: "/")
        let reference = parent.map { FileMediaReference.message(message: MessageReference($0), media: file) } ?? .standalone(media: file)
        let account = context.account
        let spec = ChatLoomVisualBubble.Image(name: name, media: file, arguments: arguments, positionFlags: nil, signal: { scale in
            chatMessageImageFile(account: account, fileReference: reference, progressive: false, scale: scale)
        })
        owner.visual.register(spec, key: key)
        return name
    }

}

private extension TelegramMediaFile {
    var voiceWaveform: AudioWaveform? {
        for attribute in attributes {
            if case let .Audio(_, _, _, _, waveform) = attribute, let waveform {
                return AudioWaveform(bitstream: waveform, bitsPerSample: 5)
            }
        }
        return nil
    }
}
