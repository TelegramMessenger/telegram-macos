import ChatCore; import LoomAppKit
import Foundation
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickerLayer
import TelegramTheme
import Localization
import ChatModeTypes
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import ChatHistoryModel
import InputView

final class ChatInputAccessoryProvider {
    private final class Images: LoomImageSource {
        var quote, poll: CGImage?
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        weak var context: (any AccountContextProtocol)?
        let thumbs = ChatInputAccessoryThumbs()

        func handles(_ name: String) -> Bool { name.hasPrefix("chatAccessory:") }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            guard let emoji = emojis[id], let context else { return nil }
            return LoomAnimatedEmoji.make(InlineStickerItem(source: .attribute(emoji)), size: size, tint: tint, context: context)
        }

        func loadImage(_ name: String, size _: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix("chatAccessory:thumb:") { return thumbs.load(name, scale: scale, update: update) }
            if name.hasPrefix("chatAccessory:quote:") { update(quote, false) }
            else if name.hasPrefix("chatAccessory:poll:") { update(poll, false) }
            return nil
        }
    }

    private weak var chatInteraction: ChatInteraction?
    let nodeReady = Promise<Bool>()
    private lazy var policy = ChatInputDocumentKinds.document("chat.input.accessory.policy").map { LoomRuntime(document: $0, trust: .app) }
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
    private let hostText = ChatInputAccessoryHostText()
    private var cachedContent: ContentKey?
    private var content: Value = .string("")
    private var lastControls: (size: NSSize, menu: Value, hasTap: Bool, progress: EditStateLoading?)?
    private typealias Update = (size: NSSize, publication: ChatInputAccessoryResolution, model: ChatAccessoryModel, appearance: Appearance)
    private var publishing = false
    private var pending: Update?

    private var backingScale: CGFloat { screen.hostWindow?.backingScaleFactor ?? System.backingScale }

    init?(chatInteraction: ChatInteraction) {
        let context = chatInteraction.context
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        images.context = context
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

    private struct ContentKey: Equatable {
        let model: ObjectIdentifier
        let header, message: ChatInputAccessoryHostText.Measurement?
        let size: NSSize
        let scale: CGFloat
        let palette: Int
        let thumb: String?
    }

    private func apply(_ update: Update) {
        let scale = backingScale, model = update.model, publication = update.publication
        let thumb = ChatInputAccessoryThumbs.key(model)
        let controls = (size: update.size, menu: publication.menu, hasTap: publication.tap != nil, progress: publication.editLoading)
        var replaced = false
        screen.performPresentationUpdate(appearance: update.appearance) { theme in
            let key = ContentKey(model: ObjectIdentifier(model), header: model.measuredHistoryHeader.map(ChatInputAccessoryHostText.Measurement.init),
                                 message: model.measuredHistoryMessage.map(ChatInputAccessoryHostText.Measurement.init),
                                 size: model.size, scale: scale, palette: theme.identity, thumb: thumb)
            displayed = publication
            screen.updateStandaloneFrame(NSRect(origin: .zero, size: update.size))
            replaced = cachedContent != key || !hostText.isCurrent
            if !replaced, let lastControls, controls == lastControls { return }
            lastControls = controls
            if replaced {
                hostText.begin()
                cachedContent = key
                let eligible = ChatInputAccessoryLoomContent.eligible(model) ? model : nil
                images.thumbs.prepare(eligible, key: thumb)
                let built = eligible.map { ChatInputAccessoryLoomContent.make($0, scale: scale, hostText: hostText, palette: theme.identity) }
                images.quote = eligible?.quoteIcon
                images.poll = (eligible as? ReplyModel)?.pollIcon
                images.emojis = built?.emojis ?? [:]
                content = built?.value ?? .string("")
            }
            let value: Value = [
                "width": loomD(update.size.width), "height": loomD(update.size.height), "canDismiss": true,
                "menu": controls.menu, "hasTap": .bool(controls.hasTap), "content": content, "thumb": .string(images.thumbs.name),
                "progress": ChatInputAccessoryLoomContent.progress(controls.progress)
            ]
            if screen.value(of: "acc") != value { screen.handle("update", [value]) }
        }
        if replaced { hostText.publish() }
    }

    func attach(to document: ChatInputDocumentHost) {
        guard !screen.isAttached else { return }
        screen.attach(to: document, role: "accessory")
        publish()
    }

    func updateLocalizationAndTheme() { publish() }

    func update(with state: ChatPresentationInterfaceState, context: any AccountContextProtocol, animated: Bool) {
        guard let chatInteraction else { return }
        let interface = state.interfaceState
        func id(_ value: MessageId) -> Value { [.string(String(value.peerId.toInt64())), .int(Int(value.namespace)), .int(Int(value.id))] }
        guard let policy, policy.handle("selectPanel", [[
            "mode": .string(ChatInputView.stateKind(state.state)), "suggested": .bool(interface.suggestPost != nil),
            "url": state.urlPreview.map { .string($0.0) } ?? .null, "disabledURL": interface.effectiveComposeDisableUrlPreview.map(Value.string) ?? .null,
            "hasPeer": .bool(state.peer != nil), "webURLRestricted": .bool(state.peer?.webUrlRestricted == true),
            "editId": interface.editState.map { id($0.message.id) } ?? .null, "ids": .list(interface.forwardMessageIds.map(id)),
            "hasForwardMessages": .bool(!interface.forwardMessages.isEmpty), "replyId": interface.replyMessageId.map { id($0.messageId) } ?? .null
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
        } else {
            nodeReady.set(.single(animated))
        }
        publish()
    }

    func isVisibility() -> Bool {
        guard publication?.model != nil, let chatInteraction else { return false }
        let mode = ChatInputView.stateKind(chatInteraction.presentation.state)
        if let visibility, visibility.mode == mode { return visibility.visible }
        guard let policy, policy.handle("accessoryVisibility", [.string(mode)]) else { return false }
        let visible = policy.value(of: "output") == .bool(true)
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

    private func publish() {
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
        return model.modelType == .classic && model.drawLine && !model.isSideAccessory && presentation.pattern == nil && presentation.giftEmojiFileId == nil && presentation.background.alphaComponent == 0 && model.measuredHistoryHeader != nil && model.measuredHistoryMessage != nil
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
        let lineY, lineH, left, media, cutout, width, scale, headerW, headerH, messageW, messageH: CGFloat
        let title, text: String, pollW, pollH, quoteW, quoteH: CGFloat, poll, quote: String
    }

    static func make(_ model: ChatAccessoryModel, scale: CGFloat, hostText: ChatInputAccessoryHostText, palette: Int) -> (value: Value, emojis: [String: TextInputTextCustomEmojiAttribute]) {
        guard let header = model.measuredHistoryHeader, let message = model.measuredHistoryMessage else { return (.string(""), [:]) }
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let lineHeight = model.size.height - model.topOffset
        let colors = model.presentation.colors
        let quote = model.quoteIcon
        let poll = (model as? ReplyModel)?.pollIcon
        let pollSize = poll?.backingSize ?? .zero
        let cutoutX: CGFloat = model.updatedMedia != nil && model.cutout?.topLeading != nil ? (message.layout.lines.first?.frame.minX ?? 0) : 0
        let firstWidth = message.layout.quotes.isEmpty ? message.layout.lines.first?.frame.width : nil
        let messageWidth = firstWidth ?? max(0, min(message.layout.size.width, message.constrainedWidth) - cutoutX)
        let headerSpans = model.headerSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let messageSpans = model.messageSpans?.displayRecords(emojis: &emojis) ?? .list([])
        let facts = Facts(
            main: ChatTextSpans.loomColor(colors.main), second: colors.secondary.map(ChatTextSpans.loomColor), third: colors.tertiary.map(ChatTextSpans.loomColor),
            secondaryAlpha: colors.secondary?.alphaComponent, lineY: model.topOffset, lineH: lineHeight, left: model.leftInset,
            media: model.mediaInset, cutout: cutoutX, width: model.size.width, scale: scale, headerW: header.layout.size.width, headerH: header.layout.size.height,
            messageW: messageWidth, messageH: message.layout.size.height, title: model.headerSpans?.string ?? "", text: model.messageSpans?.string ?? "",
            pollW: pollSize.width, pollH: pollSize.height, quoteW: quote?.backingSize.width ?? 0, quoteH: quote?.backingSize.height ?? 0,
            poll: poll.map { "chatAccessory:poll:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? "",
            quote: quote.map { "chatAccessory:quote:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
        )
        guard case let .record(record) = facts.loomValue else { return (.string(""), [:]) }
        return (.record(record.merging([
            "header": hostText.spans(headerSpans, field: "header", text: header, width: header.layout.size.width, palette: palette),
            "message": hostText.spans(messageSpans, field: "message", text: message, width: messageWidth, palette: palette)
        ])), emojis)
    }
}
