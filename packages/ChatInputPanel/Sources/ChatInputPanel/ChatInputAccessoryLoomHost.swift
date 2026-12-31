import ChatCore
import Foundation
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import Localization
import ChatModeTypes
import InputDataUI
import LoomApp; import LoomCore
import LoomUI
import LoomTelegram
import ChatHistoryModel
import InputView
import TelegramUtils

final class ChatInputAccessoryProvider {
    private final class Images: LoomImageSource {
        var quote, poll: LoomPixelImage?
        let thumbs = ChatInputAccessoryThumbs()

        func handles(_ name: String) -> Bool { name.hasPrefix("chatAccessory:") }

        func loadImage(_ name: String, size _: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix("chatAccessory:thumb:") { return thumbs.load(name, scale: scale, update: update) }
            if name.hasPrefix("chatAccessory:quote:") { update(quote, false) }
            else if name.hasPrefix("chatAccessory:poll:") { update(poll, false) }
            return nil
        }
    }

    private weak var chatInteraction: ChatInteraction?
    let nodeReady = Promise<Bool>()
    private lazy var policy = ChatInputDocumentKinds.document("chat.input.accessory.policy").map { Rules(document: $0, trust: .app) }
    private var visibility: (mode: String, visible: Bool)?
    private var publication: ChatInputAccessoryResolution?
    private var lastMeasurementWidth: CGFloat?
    private var layoutSize: NSSize = .zero
    private struct PublishedLayout: Equatable {
        let size: NSSize
        let scale: CGFloat
        let palette: Int?
        let language: ObjectIdentifier
    }
    private var publishedLayout: PublishedLayout?
    private weak var publishedLayoutPublication: ChatInputAccessoryResolution?
    private(set) var size: NSSize = .zero

    private let screen: ChatInputPartScreen
    private var displayed: ChatInputAccessoryResolution?
    private let images = Images()
    private var emojiFrames: [String: EmojiFrameRegistration] = [:]
    private typealias Update = (size: NSSize, publication: ChatInputAccessoryResolution, model: ChatAccessoryModel, appearance: Appearance)
    private var publishing = false
    private var pending: Update?

    private var backingScale: CGFloat { screen.hostWindow?.backingScaleFactor ?? System.backingScale }

    init?(chatInteraction: ChatInteraction) {
        let context = chatInteraction.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.accessory", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: .zero, images: images, automaticallyUpdatesAppearance: false) else { return nil }
        screen.role = "accessory"
        self.chatInteraction = chatInteraction
        self.screen = screen
        screen.onEvent = { [weak self] name, args in
            guard let current = self?.displayed else { return }
            switch name {
            case "partTap": current.tap?()
            case "partDismiss": current.dismiss?()
            case "partPick": if let id = args.last?.asString, id.utf8.count <= 64 { current.pick?(id) }
            default: break
            }
        }
    }

    private func apply(_ update: Update) {
        let publication = update.publication, model = ChatInputAccessoryLoomContent.eligible(update.model) ? update.model : nil
        screen.performPresentationUpdate(appearance: update.appearance) { _ in
            displayed = publication
            screen.updateStandaloneFrame(NSRect(origin: .zero, size: update.size))
            images.thumbs.prepare(model, key: ChatInputAccessoryThumbs.key(update.model))
            images.quote = model?.quoteIcon
            images.poll = (model as? ReplyModel)?.pollIcon
            let content = model.map { ChatInputAccessoryLoomContent.make($0, scale: backingScale) }
            let context = chatInteraction?.context
            emojiFrames = content?.emojis.compactMapValues { emoji in
                context.flatMap { EmojiFrames.register(fileId: emoji.fileId, file: emoji.file, context: $0, explicitColor: emoji.color) }
            } ?? [:]
            let value: Value = [
                "width": loomD(update.size.width), "height": loomD(update.size.height), "canDismiss": true,
                "menu": publication.menu, "hasTap": .bool(publication.tap != nil), "content": content?.value ?? .string(""), "thumb": .string(images.thumbs.name),
                "emojiFrames": .record(LoomRecord(emojiFrames.mapValues { ["key": .string($0.key), "ink": $0.tint.map { .string(ChatTextSpans.loomColor($0)) } ?? .null] })),
                "liteEmoji": .bool(context?.isLite(.emoji) == true),
                "progress": ChatInputAccessoryLoomContent.progress(publication.editLoading)
            ]
            if screen.value(of: "acc") != value { screen.handle("update", [value]) }
        }
    }

    func attach(to document: ChatInputDocumentHost) {
        guard !screen.isAttached else { return }
        screen.attach(to: document, role: "accessory")
        publish()
    }

    func update(with state: ChatPresentationInterfaceState, context: any AccountContextProtocol, animated: Bool) {
        guard let chatInteraction else { return }
        let interface = state.interfaceState
        if publication == nil, interface.suggestPost == nil, state.urlPreview == nil, interface.editState == nil,
           interface.forwardMessages.isEmpty, interface.replyMessageId == nil { return nodeReady.set(.single(animated)) }
        func id(_ value: EngineMessage.Id) -> Value { [.string(String(value.peerId.toInt64())), .int(Int(value.namespace)), .int(Int(value.id))] }
        guard let policy, policy.handle("selectPanel", [[
            "mode": .string(ChatInputView.stateKind(state.state)), "suggested": .bool(interface.suggestPost != nil),
            "url": state.urlPreview.map { .string($0.0) } ?? .null, "disabledURL": interface.effectiveComposeDisableUrlPreview.map(Value.string) ?? .null,
            "hasPeer": .bool(state.peer != nil), "webURLRestricted": .bool(state.peer?.webUrlRestricted == true),
            "editId": interface.editState.map { id($0.message.id) } ?? .null, "ids": .list(interface.forwardIdsForSending.map(id)),
            "hasForwardMessages": .bool(!interface.forwardMessages.isEmpty), "replyId": interface.forwardIdsForSending.isEmpty ? interface.replyMessageId.map { id($0.messageId) } ?? .null : .null
        ]]) else { return }
        let publication = ChatInputAccessoryResolution(panel: policy.value(of: "output")?.asString, state: state, context: context, chatInteraction: chatInteraction)
        self.publication = publication
        if let model = publication.model {
            if let width = lastMeasurementWidth { measureSize(width) }
            nodeReady.set(model.nodeReady.get() |> deliverOnMainQueue |> map { [weak self, weak publication] _ in
                if let self, let publication, self.publication === publication {
                    publication.ready = true
                    publication.measuredWidth = nil
                    if let width = self.lastMeasurementWidth { self.measureSize(width) }
                    self.publish()
                }
                return animated
            })
        } else { nodeReady.set(.single(animated)) }
        publish()
    }

    func isVisibility() -> Bool {
        guard publication?.model != nil, let chatInteraction else { return false }
        let mode = ChatInputView.stateKind(chatInteraction.presentation.state)
        if let visibility, visibility.mode == mode { return visibility.visible }
        guard let output = policy?.run("accessoryVisibility", [.string(mode)], reading: "output") else { return false }
        let visible = output == .bool(true)
        visibility = (mode, visible)
        return visible
    }

    func measureSize(_ width: CGFloat) {
        lastMeasurementWidth = width
        guard let publication, let model = publication.model, publication.measuredWidth != width else { return }
        model.measureSize(width - 10 - (model.cutout?.topLeading?.width ?? 0))
        size = NSMakeSize(width, model.size.height)
        if publication.ready { publication.measuredWidth = width }
    }

    func updateLayout(_ size: NSSize) {
        layoutSize = size
        guard !screen.isAttached || publishedLayout != currentLayout || publishedLayoutPublication !== publication else { return }
        publish()
    }

    private var currentLayout: PublishedLayout {
        PublishedLayout(size: layoutSize, scale: backingScale, palette: screen.menuView?.theme.identity,
                        language: ObjectIdentifier(appCurrentLanguage))
    }

    func publish() {
        guard let publication, screen.presenter != nil else { return }
        guard let model = publication.model else {
            displayed = publication
            return
        }
        guard publication.ready, publication.measuredWidth != nil, layoutSize.height > 0 else { return }
        if screen.isAttached {
            publishedLayout = currentLayout
            publishedLayoutPublication = publication
        }
        pending = (size: layoutSize, publication: publication, model: model, appearance: appAppearance)
        guard !publishing else { return }
        publishing = true
        defer { publishing = false }
        while let update = pending {
            pending = nil
            apply(update)
        }
    }
}

enum ChatInputAccessoryLoomContent {
    fileprivate static func eligible(_ model: ChatAccessoryModel) -> Bool {
        let kind = type(of: model)
        guard kind == ReplyModel.self || kind == ChatInputAccessoryPreview.self,
              !model.isSummarize else { return false }
        let presentation = model.presentation
        return model.modelType == .classic && model.drawLine && !model.isSideAccessory && presentation.pattern == nil && presentation.giftEmojiFileId == nil && presentation.background.alphaComponent == 0 && model.measuredHistoryMessage != nil
    }

    static func progress(_ state: EditStateLoading?) -> Value {
        switch state {
        case .loading?: return "loading"
        case let .progress(value)?: return .double(Double(value))
        default: return .null
        }
    }

    private struct Facts: LoomEncodableRecord {
        let main: String, second, third: String?, secondaryAlpha: CGFloat?
        let lineY, lineH, left, media, cutout, width, scale, headerH, messageH: CGFloat
        let title, text: String, pollW, pollH, quoteW, quoteH: CGFloat, poll, quote: String
    }

    static func make(_ model: ChatAccessoryModel, scale: CGFloat) -> (value: Value, emojis: [String: TextInputTextCustomEmojiAttribute]) {
        guard let message = model.measuredHistoryMessage else { return (.string(""), [:]) }
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let lineHeight = model.size.height - model.topOffset
        let colors = model.presentation.colors
        let quote = model.quoteIcon
        let poll = (model as? ReplyModel)?.pollIcon
        let pollSize = poll?.backingSize ?? .zero
        let cutoutX: CGFloat = model.updatedMedia != nil && model.cutout?.topLeading != nil ? (message.layout.lines.first?.frame.minX ?? 0) : 0
        let headerSpans = model.headerSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let messageSpans = model.messageSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let facts = Facts(
            main: ChatTextSpans.loomColor(colors.main), second: colors.secondary.map(ChatTextSpans.loomColor), third: colors.tertiary.map(ChatTextSpans.loomColor),
            secondaryAlpha: colors.secondary?.alphaComponent, lineY: model.topOffset, lineH: lineHeight, left: model.leftInset,
            media: model.mediaInset, cutout: cutoutX, width: model.size.width, scale: scale, headerH: model.measuredHistoryHeader?.layout.size.height ?? 0,
            messageH: message.layout.size.height, title: model.headerSpans?.string ?? "", text: model.messageSpans?.string ?? "",
            pollW: pollSize.width, pollH: pollSize.height, quoteW: quote?.backingSize.width ?? 0, quoteH: quote?.backingSize.height ?? 0,
            poll: poll.map { "chatAccessory:poll:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? "",
            quote: quote.map { "chatAccessory:quote:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
        )
        guard case let .record(record) = facts.loomValue else { return (.string(""), [:]) }
        return (.record(record.merging([
            "header": headerSpans, "message": messageSpans
        ])), emojis)
    }
}
