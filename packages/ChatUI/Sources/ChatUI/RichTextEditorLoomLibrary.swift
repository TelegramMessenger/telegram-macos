import Cocoa
import AppAnalytics
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import RichTextEditorViews
import RichTextEditorCore
import struct RichTextEditorCore.Document
import InAppSettings
import TelegramContext
import TelegramTheme
import TelegramUtils
import MessageUtils
import ChatHistoryModel
import AlertsUI
import InputDataUI
import InstantPageRendering
import InputView
import LoomCore
import LoomTelegram
import LoomUI

public final class ActionBox {
    var action: (() -> Void)?
}

private func richTextScheduleRequest(chatInteraction: ChatInteraction, analyticsContext: AnalyticsContext) -> ((@escaping (Date, Int32?) -> Void) -> Void)? {
    guard case .scheduled = chatInteraction.mode, let peer = chatInteraction.peer else { return nil }
    let context = chatInteraction.interactionContext
    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
    return { selected in
        let current = chatInteraction.captureAnalyticsContext(inherited: origin)
        let analyticsPresentation = current.beginPresentation()
        defer { analyticsPresentation.end() }
        showDateSelector(chatDateSelector(context: context, mode: .schedule(peer.id), analyticsContext: current, selectedAt: { date, repeatPeriod in
            let current = chatInteraction.captureAnalyticsContext(inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            selected(date, repeatPeriod)
        }), for: context.window)
    }
}

private func richTextSendMenuItems(chatInteraction: ChatInteraction, analyticsContext: AnalyticsContext) -> ((@escaping (Bool, ChatInteraction.Schedule?) -> Void) -> [ContextMenuItem]?) {
    let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
    return { [weak chatInteraction] send in
        guard let chatInteraction else { return nil }
        let current = chatInteraction.captureAnalyticsContext(inherited: origin)
        let analyticsPresentation = current.beginPresentation()
        defer { analyticsPresentation.end() }
        return sendMessageMenuItems(chatInteraction: chatInteraction, analyticsContext: current, send: { silent, schedule in
            let current = chatInteraction.captureAnalyticsContext(inherited: origin)
            let analyticsPresentation = current.beginPresentation()
            defer { analyticsPresentation.end() }
            send(silent, schedule)
        })
    }
}

func richTextThreadReplySubject(chatInteraction: ChatInteraction) -> EngineMessageReplySubject? {
    return makeThreadReplySubject(peerId: chatInteraction.peerId, threadId: chatInteraction.chatLocation.threadId, isMonoforum: chatInteraction.isMonoforum)
}

func confirmSecretChatRichTextFallback(window: Window, blocks: [RichTextOutgoingBlock], send: @escaping (String, [MessageAttribute]) -> Void) {
    guard let fallback = secretChatRichTextFallback(from: blocks) else {
        let information = L.richText.editorWindowControllerSecretChatEmptyDraft
        alert(for: window, info: information)
        return
    }
    let header = L.richText.editorWindowControllerSendFormattedText
    let information = L.richText.editorWindowControllerSecretChatFormattedTextInfo
    verifyAlert_button(for: window, header: header, information: information, ok: L.modal.send, successHandler: { _ in
        let attributes = fallback.entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: fallback.entities)]
        send(fallback.text, attributes)
    })
}

private func richTextEnqueue(chatInteraction: ChatInteraction, text: String, attributes: [MessageAttribute], analyticsContext: AnalyticsContext) {
    let analyticsContext = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
    let analyticsPresentation = analyticsContext.beginPresentation()
    defer { analyticsPresentation.end() }
    let context = chatInteraction.interactionContext
    var attributes = attributes
    if let price = chatInteraction.presentation.sendPaidMessageStars {
        attributes.append(PaidStarsMessageAttribute(stars: price, postponeSending: false))
    }
    let message: EnqueueMessage = .message(text: text, attributes: attributes, inlineStickers: [:],
                                           mediaReference: nil, threadId: chatInteraction.chatLocation.threadId,
                                           replyToMessageId: chatInteraction.presentation.interfaceState.replyMessageId ?? richTextThreadReplySubject(chatInteraction: chatInteraction), replyToStoryId: nil, localGroupingKey: nil,
                                           correlationId: nil, bubbleUpEmojiOrStickersets: [])
    if let customChatContents = chatInteraction.mode.customChatContents {
        _ = analyticsContext.preservingPresentation(customChatContents.enqueueMessages(messages: [message])).start()
    } else {
        _ = analyticsContext.preservingPresentation(enqueueMessages(account: context.account, peerId: chatInteraction.peerId, messages: [message])).start()
    }
    chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedReplyMessageId(nil) } }
    if chatInteraction.mode != .scheduled, attributes.contains(where: { $0 is OutgoingScheduleInfoMessageAttribute }) {
        delay(0.1, closure: { [weak chatInteraction] in
            guard let chatInteraction else { return }
            let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
            let analyticsPresentation = origin.beginPresentation()
            defer { analyticsPresentation.end() }
            chatInteraction.openScheduledMessages()
        })
    }
}

@available(macOS 12, *)
public func showRichTextEditor(chatInteraction: ChatInteraction, morphSource: (() -> NSView?)? = nil) {
    let analyticsContext = chatInteraction.captureAnalyticsContext()
    let context = chatInteraction.interactionContext
    chatInteraction.storePendingRichTextDraft?()

    var initialDocument: Document?
    var initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])?
    if let draft = chatInteraction.richTextDraft {
        initialDraft = richTextOutgoing(from: draft)
        chatInteraction.setRichTextDraft(nil, persist: false)
    } else {
        let inputState = chatInteraction.presentation.effectiveInput
        let composerText = inputState.inputText
        if !composerText.isEmpty {
            let parsed = inputState.subInputState(from: NSMakeRange(0, composerText.length))
            initialDocument = richTextDocument(text: parsed.inputText, entities: parsed.messageTextEntities())
            chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(ChatTextInputState()) } }
        }
    }

    guard let controller = composerEditorController(chatInteraction: chatInteraction, initialDocument: initialDocument, initialDraft: initialDraft, analyticsContext: analyticsContext) else { return }
    showModal(with: controller, for: context.window, morphSource: morphSource)
}

@available(macOS 12, *)
private func composerEditorController(chatInteraction: ChatInteraction, initialDocument: Document?, initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])?, analyticsContext: AnalyticsContext) -> ModalViewController? {
    let context = chatInteraction.interactionContext
    let flushDraft = ActionBox()
    chatInteraction.storePendingRichTextEditorDraft = { flushDraft.action?() }
    guard let controller = RichTextEditorController(context: context, initialDocument: initialDocument, initialDraft: initialDraft, isSecretChat: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat, requestScheduleDate: richTextScheduleRequest(chatInteraction: chatInteraction, analyticsContext: analyticsContext), sendMenuItems: richTextSendMenuItems(chatInteraction: chatInteraction, analyticsContext: analyticsContext), onCancel: { composed in
        chatInteraction.storePendingRichTextEditorDraft = nil
        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        switch composed {
        case let .rich(instantPage):
            chatInteraction.setRichTextDraft(instantPage, analyticsContext: origin)
        case let .plain(text, entities):
            chatInteraction.setRichTextDraft(nil)
            guard !text.isEmpty else { return }
            let attributes = chatTextAttributes(from: TextEntitiesMessageAttribute(entities: entities))
            let state = ChatTextInputState(inputText: text, selectionRange: text.length ..< text.length, attributes: attributes)
            let formatted = state.makeAttributeString(addPreAsBlock: true)
            let fenced = origin.isExcluded || origin.scope?.isValid != true ? chatInputTextExcludingAnalytics(formatted) : formatted
            let restored = ChatTextInputState(attributedText: fenced, selectionRange: fenced.length ..< fenced.length)
            chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedInputState(restored) } }
        case .empty:
            chatInteraction.setRichTextDraft(nil)
        }
    }, autosaveDraft: { [weak chatInteraction] page in
        chatInteraction?.persistRichTextDraft(page)
    }, flushDraft: flushDraft, confirmSend: { [weak chatInteraction] confirmed, cancelled in
        guard let chatInteraction else {
            cancelled()
            return
        }
        confirmChatPaidMessages(chatInteraction, count: 1, analyticsContext: chatInteraction.captureAnalyticsContext(inherited: analyticsContext), invoke: confirmed, cancelled: cancelled)
    }, analyticsContext: analyticsContext, send: { text, attributes in
        chatInteraction.storePendingRichTextEditorDraft = nil
        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        chatInteraction.setRichTextDraft(nil)
        richTextEnqueue(chatInteraction: chatInteraction, text: text, attributes: attributes, analyticsContext: origin)
    }) else {
        chatInteraction.storePendingRichTextEditorDraft = nil
        return nil
    }
    controller.analyticsContext = analyticsContext
    return controller
}

@available(macOS 12, *)
public func showRichTextEditor(chatInteraction: ChatInteraction, seeding document: Document) {
    let surrounding = RichTextComposerPasteMerge.surroundingBlocks(chatInteraction.presentation.effectiveInput)
    var seeded = document
    seeded.blocks = RichTextComposerPasteMerge.merge(fragment: document.blocks, before: surrounding.before, after: surrounding.after)
    if let editState = chatInteraction.presentation.interfaceState.editState {
        showRichTextEditor(chatInteraction: chatInteraction, editing: editState.message, seeding: seeded)
        return
    }
    guard chatInteraction.richTextDraft == nil else {
        guard let controller = composerEditorController(chatInteraction: chatInteraction, initialDocument: document, initialDraft: nil, analyticsContext: Analytics.shared.unresolvedContext()) else { return }
        showModal(with: controller, for: chatInteraction.interactionContext.window)
        return
    }
    guard let controller = composerEditorController(chatInteraction: chatInteraction, initialDocument: seeded, initialDraft: nil, analyticsContext: Analytics.shared.unresolvedContext()) else { return }
    RichTextComposerPasteMerge.clearComposer(chatInteraction)
    showModal(with: controller, for: chatInteraction.interactionContext.window)
}

@available(macOS 12, *)
public func showRichTextEditor(chatInteraction: ChatInteraction, refetching messageId: MessageId) {
    let analyticsContext = chatInteraction.captureAnalyticsContext(sourcePeerId: messageId.peerId)
    let context = chatInteraction.interactionContext
    let editedMessageId = chatInteraction.presentation.interfaceState.editState?.message.id
    _ = analyticsContext.preservingPresentation(context.account.postbox.messagesAtIds([messageId]) |> deliverOnMainQueue).start(next: { messages in
        guard let message = messages.first, message.id == messageId,
              let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first else { return }
        guard chatInteraction.presentation.interfaceState.editState?.message.id == editedMessageId else { return }
        let origin = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(inherited: analyticsContext).restricting(peerId: message.id.peerId)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        if let editState = chatInteraction.presentation.interfaceState.editState {
            let surrounding = RichTextComposerPasteMerge.surroundingBlocks(chatInteraction.presentation.effectiveInput)
            var seeded = richTextDocument(from: rich.instantPage)
            seeded.blocks = RichTextComposerPasteMerge.merge(fragment: seeded.blocks, before: surrounding.before, after: surrounding.after)
            showRichTextEditor(chatInteraction: chatInteraction, editing: editState.message, seeding: seeded)
            return
        }
        var draft = richTextOutgoing(from: rich.instantPage)
        let keepsComposer = chatInteraction.richTextDraft == nil
        if keepsComposer {
            let surrounding = RichTextComposerPasteMerge.surroundingBlocks(chatInteraction.presentation.effectiveInput)
            draft.blocks = outgoingBlocks(fromSelection: surrounding.before) + draft.blocks + outgoingBlocks(fromSelection: surrounding.after)
        }
        guard let controller = composerEditorController(chatInteraction: chatInteraction, initialDocument: nil, initialDraft: draft, analyticsContext: origin) else { return }
        if keepsComposer {
            RichTextComposerPasteMerge.clearComposer(chatInteraction)
        }
        showModal(with: controller, for: context.window)
    })
}

@available(macOS 12, *)
public func showRichTextEditor(chatInteraction: ChatInteraction, editing message: Message, seeding seededDocument: Document? = nil) {
    let analyticsContext = message.containsSecretMedia ? Analytics.shared.unresolvedContext() : chatInteraction.captureAnalyticsContext(sourcePeerId: message.id.peerId)
    let context = chatInteraction.interactionContext
    let messageId = message.id
    let scheduleInfo: OutgoingScheduleInfoMessageAttribute? = message.isScheduledMessage
        ? OutgoingScheduleInfoMessageAttribute(scheduleTime: message.scheduleTime ?? message.timestamp, repeatPeriod: message.scheduleRepeatPeriod)
        : nil
    var initialDocument: Document?
    var initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])?
    if let seededDocument {
        initialDocument = seededDocument
    } else if let rich = message.attributes.compactMap({ $0 as? RichTextMessageAttribute }).first {
        initialDraft = richTextOutgoing(from: rich.instantPage)
    } else {
        initialDocument = richTextDocument(from: message)
    }
    guard let controller = RichTextEditorController(context: context, initialDocument: initialDocument, initialDraft: initialDraft, isEditing: true, isSecretChat: chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat, onDeleteMessage: { [weak chatInteraction] in
        guard let chatInteraction else { return }
        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        chatInteraction.deleteMessages([messageId], nil)
    }, analyticsContext: analyticsContext, send: { text, attributes in
        let origin = chatInteraction.captureAnalyticsContext(inherited: analyticsContext)
        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }
        let entities = attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.first
        let richText = attributes.compactMap { $0 as? RichTextMessageAttribute }.first
        _ = origin.preservingPresentation(context.engine.messages.requestEditMessage(messageId: messageId, text: text, media: .keep, entities: entities, richText: richText, inlineStickers: [:], scheduleInfoAttribute: scheduleInfo) |> deliverOnMainQueue).start(next: { [weak chatInteraction] progress in
            guard case .done(true) = progress, let chatInteraction else { return }
            chatInteraction.update { current in
                guard current.interfaceState.editState?.message.id == messageId else { return current }
                return current.updatedInterfaceState { $0.withoutEditMessage() }
            }
        }, error: { _ in
            showModalText(for: context.window, text: L.unscoped.unknownError)
        })
    }) else { return }
    controller.analyticsContext = analyticsContext
    showModal(with: controller, for: context.window)
}

@available(macOS 12, *)
public enum RichTextEditorLoomLibrary {
    public struct EditorScreen {
        public let state: [String: Value]
        public let libraries: LoomLibraries
        public let media: LoomNativeControlFactory
        public let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        public let onClose: () -> Void
    }

    public struct FormulaScreen {
        public let libraries: LoomLibraries
    }

    public struct ButtonEditorScreen {
        public let state: [String: Value]
        public let libraries: LoomLibraries
        public let media: LoomNativeControlFactory
        public let mediaMeasure: LoomNativeControlMeasure
        public let apply: (Value) -> ButtonRef?
        public let onClose: () -> Void
    }

    static let canvasPrefix = "richTextEditor.canvas:"
    static let buttonPreviewPrefix = "richTextButton.preview:"
    static let iconPrefix = "richEditorIcon:"
    static let formulaImagePrefix = "richTextFormula:"

    public static func editorEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var context = base.refresh()
            let fallback = context.theme.images
            var cache: [String: CGImage] = [:]
            context.theme.images = { name in
                guard name.hasPrefix(iconPrefix) else { return fallback?(name) }
                if let cached = cache[name] { return cached }
                guard let rendered = renderToolbarIcon(String(name.dropFirst(iconPrefix.count))) else { return nil }
                if cache.count < 24 { cache[name] = rendered }
                return rendered
            }
            return context
        }
    }

    public static func formulaEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        let resolver = base.resolver
        return LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust) {
            var context = base.refresh()
            let fallback = context.theme.images
            var cache: [String: CGImage] = [:]
            context.theme.images = { name in
                guard name.hasPrefix(formulaImagePrefix) else { return fallback?(name) }
                if let cached = cache[name] { return cached }
                guard let rendered = renderFormulaImage(name) else { return nil }
                if cache.count >= 4 { cache.removeAll() }
                cache[name] = rendered
                return rendered
            }
            return context
        }
    }

    private static func renderToolbarIcon(_ key: String) -> CGImage? {
        let colors = theme.colors
        switch key {
        case "close":
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            let img = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            return (img ?? NSImage()).precomposed(colors.text)
        case "format":
            return TelegramThemeHooks.shared.image(.iconRichTextFormat).precomposed(colors.text)
        case "list":
            return TelegramThemeHooks.shared.image(.iconRichTextList).precomposed(colors.text)
        case "quote":
            return TelegramThemeHooks.shared.image(.iconRichTextQuote).precomposed(colors.text)
        case "table":
            return TelegramThemeHooks.shared.image(.iconRichTextTable).precomposed(colors.text)
        case "attach":
            return TelegramThemeHooks.shared.image(.iconRichTextAttach).precomposed(colors.text)
        case "link":
            return TelegramThemeHooks.shared.image(.iconRichTextLink).precomposed(colors.text)
        case "ai":
            return TelegramThemeHooks.shared.image(.iconAiRichComposer).precomposed(colors.text)
        case "emoji":
            return TelegramThemeHooks.shared.image(.iconRichTextEmoji).precomposed(colors.text)
        case "send":
            return TelegramThemeHooks.shared.image(.iconSendMessageLarge).precomposed(colors.underSelectedColor)
        case "starBadge":
            let outline = TelegramThemeHooks.shared.image(.iconMenuStarOutline).precomposed(colors.background)
            let star = TelegramThemeHooks.shared.image(.iconMenuStar)._cgImage
            let size = outline.backingSize
            return generateImage(size, contextGenerator: { sz, ctx in
                ctx.clear(sz.bounds)
                ctx.draw(outline, in: sz.bounds)
                if let star {
                    ctx.draw(star, in: sz.bounds.focus(star.backingSize))
                }
            })
        case "lockBadge":
            let ring: CGFloat = 2
            let badgeSize = NSMakeSize(20 + ring * 2, 20 + ring * 2)
            let lockIcon = TelegramThemeHooks.shared.image(.iconRichEditorLock).precomposed(colors.underSelectedColor)
            return generateImage(badgeSize, contextGenerator: { size, ctx in
                ctx.clear(size.bounds)
                ctx.setFillColor(colors.background.cgColor)
                ctx.fillEllipse(in: size.bounds)
                ctx.setFillColor(colors.accent.cgColor)
                ctx.fillEllipse(in: size.bounds.insetBy(dx: ring, dy: ring))
                ctx.draw(lockIcon, in: size.bounds.focus(NSMakeSize(12, 12)))
            })
        default:
            return nil
        }
    }

    private static func renderFormulaImage(_ name: String) -> CGImage? {
        guard name.hasPrefix(formulaImagePrefix) else { return nil }
        let suffix = String(name.dropFirst(formulaImagePrefix.count))
        let isEmpty = suffix == "empty"
        let latex: String
        if isEmpty {
            latex = "E=mc^2"
        } else if suffix.hasPrefix("expr:") {
            latex = String(suffix.dropFirst(5))
        } else {
            return nil
        }
        let color = isEmpty ? theme.colors.grayText.withAlphaComponent(0.35) : theme.colors.text
        guard let att = instantPageMathAttachmentForAuthoring(latex: latex, fontSize: 24, textColor: color, mode: .block) else {
            return nil
        }
        return att.rendered.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    static func measureFormulaPreview(latex raw: String, maxWidth: CGFloat) -> Value {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let renderLatex = trimmed.isEmpty ? "E=mc^2" : trimmed
        let renderColor = trimmed.isEmpty ? theme.colors.grayText.withAlphaComponent(0.35) : theme.colors.text
        if let att = instantPageMathAttachmentForAuthoring(latex: renderLatex, fontSize: 24, textColor: renderColor, mode: .block),
           att.rendered.image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil {
            let natural = att.rendered.size
            let width: CGFloat
            let height: CGFloat
            if natural.width > maxWidth, natural.width > 0 {
                let scale = maxWidth / natural.width
                width = maxWidth
                height = floor(natural.height * scale)
            } else {
                width = natural.width
                height = natural.height
            }
            let imageKey = trimmed.isEmpty ? "\(formulaImagePrefix)empty" : "\(formulaImagePrefix)expr:\(trimmed)"
            return .record([
                "image": .string(imageKey),
                "width": .double(Double(width)),
                "height": .double(Double(height)),
                "status": .string("ok"),
            ])
        }
        return .record([
            "image": .string(""),
            "width": .double(0),
            "height": .double(0),
            "status": .string(trimmed.isEmpty ? "empty" : "invalid"),
        ])
    }

    static func measureToastReserve(width: CGFloat, isEditing: Bool) -> Int {
        let toastText = isEditing
            ? L.richTextEditorWindow.premiumToastEdit
            : L.richTextEditorWindow.premiumToastSend
        let attr = parseMarkdownIntoAttributedString(toastText, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.text),
            bold: MarkdownAttributeSet(font: .medium(.text), textColor: theme.colors.text),
            link: MarkdownAttributeSet(font: .normal(.text), textColor: theme.colors.link),
            linkAttribute: { _ in nil }
        ))
        let layout = TextViewLayout(attr, maximumNumberOfLines: 2, alignment: .center)
        layout.measure(width: max(120, width - 80))
        let toastHeight = layout.layoutSize.height + 16
        return Int(ceil(toastHeight + 9))
    }

    public static func make(
        context: any AccountContextProtocol,
        initialDocument: Document? = nil,
        initialDraft: (blocks: [RichTextOutgoingBlock], media: [String: Media])? = nil,
        isEditing: Bool = false,
        isSecretChat: Bool = false,
        requestScheduleDate: ((@escaping (Date, Int32?) -> Void) -> Void)? = nil,
        sendMenuItems: ((@escaping (Bool, ChatInteraction.Schedule?) -> Void) -> [ContextMenuItem]?)? = nil,
        onDeleteMessage: (() -> Void)? = nil,
        onCancel: ((ComposedRichMessage) -> Void)? = nil,
        autosaveDraft: ((InstantPage?) -> Void)? = nil,
        flushDraft: ActionBox? = nil,
        confirmSend: ((@escaping () -> Void, @escaping () -> Void) -> Void)? = nil,
        analyticsContext: AnalyticsContext? = nil,
        send: @escaping (_ text: String, _ attributes: [MessageAttribute]) -> Void
    ) -> EditorScreen {
        let session = EditorSession(
            context: context,
            initialDocument: initialDocument,
            initialDraft: initialDraft,
            isEditing: isEditing,
            isSecretChat: isSecretChat,
            requestScheduleDate: requestScheduleDate,
            sendMenuItems: sendMenuItems,
            onDeleteMessage: onDeleteMessage,
            onCancel: onCancel,
            autosaveDraft: autosaveDraft,
            flushDraft: flushDraft,
            confirmSend: confirmSend,
            analyticsContext: analyticsContext,
            send: send
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.richTextEditor])
        libraries.implementSource("richTextEditor.status") { _, _, update in
            let token = session.addStatusListener(update)
            return { [weak weakSession = session] in
                weakSession?.removeStatusListener(token)
            }
        }
        libraries.implement("richTextEditor.toastReserve") { args in
            guard args.count == 2 else { return .int(0) }
            let width = CGFloat(args[0].asDouble ?? 560)
            let editing = args[1].isTruthy
            return .int(measureToastReserve(width: width, isEditing: editing))
        }
        libraries.implementAction("richTextEditor.prepareSend") { args, call in
            guard let event = args.first?.text else { return }
            let (id, kind) = session.prepareSend(silent: false, schedule: nil)
            call.send(event, [.int(id), .string(kind)])
        }
        libraries.implementAction("richTextEditor.showSendMenu") { args, call in
            guard args.count == 2, let view = call.origin as? LoomView else { return }
            let event = args[0].text
            let elementId = args[1].text
            session.showSendMenu(elementId: elementId, in: view) { id, kind in
                call.send(event, [.int(id), .string(kind)])
            }
        }
        libraries.implementAction("richTextEditor.commitSend") { args, _ in
            guard args.count == 2, let snapshotId = args[0].asInt else { return }
            session.commitSend(snapshotId: snapshotId, mode: args[1].text)
        }
        libraries.implementAction("richTextEditor.deleteMessage") { _, _ in
            session.deleteMessage()
        }
        libraries.implementAction("richTextEditor.cancel") { args, _ in
            session.cancel(discard: args.first?.isTruthy ?? false)
        }
        libraries.implementAction("richTextEditor.handleClose") { args, call in
            guard let event = args.first?.text else { return }
            if session.handleCloseComposition() {
                return
            }
            call.send(event, [])
        }
        libraries.implementAction("richTextEditor.handleReturn") { _, call in
            session.handleReturnKey { id, kind in
                call.send("sendReady", [.int(id), .string(kind)])
            }
        }
        libraries.implementAction("richTextEditor.showMenu") { args, call in
            guard let kind = args.first?.text, let view = call.origin as? LoomView else { return }
            session.showToolbarMenu(kind: kind, in: view)
        }
        libraries.implementAction("richTextEditor.openLink") { _, _ in
            session.openLink()
        }
        libraries.implementAction("richTextEditor.openEmoji") { args, call in
            guard let elementId = args.first?.text, let view = call.origin as? LoomView else { return }
            session.openEmoji(elementId: elementId, in: view)
        }
        libraries.implementAction("richTextEditor.openAI") { _, _ in
            session.openAI()
        }
        libraries.implementAction("richTextEditor.openPremium") { _, _ in
            session.openPremium()
        }
        let state: [String: Value] = [
            "isEditing": .bool(isEditing),
            "isSecretChat": .bool(isSecretChat),
            "isPremium": .bool(context.isPremium),
            "hasSendMenu": .bool(sendMenuItems != nil),
            "modalWidth": .int(560),
            "status": session.currentStatusValue(),
        ]
        return EditorScreen(
            state: state,
            libraries: libraries,
            media: { element, _ in
                guard element.style.image.hasPrefix(canvasPrefix) else { return nil }
                return RichTextEditorCanvasControl(session: session)
            },
            modal: { screen, interactions, size in
                let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
                screen.analyticsContext = session.analyticsContext
                modal.analyticsContext = session.analyticsContext
                screen.hostedTextInputResponder = { [weak session] in
                    guard let editor = session?.editor, editor.window != nil else { return nil }
                    return editor.inputResponder
                }
                session.modal = modal
                session.screen = screen
                modal.onAppear = { [weak weakSession = session] _ in
                    weakSession?.handleAppear()
                }
                return modal
            },
            onClose: {
                session.handleDisappear()
            }
        )
    }

    public static func makeFormula() -> FormulaScreen {
        let libraries = LoomLibraries([LoomTelegramLibraries.richTextEditor])
        libraries.implement("richTextEditor.formulaPreview") { args in
            guard args.count == 2 else { return .record(["image": .string(""), "width": .double(0), "height": .double(0), "status": .string("empty")]) }
            return measureFormulaPreview(latex: args[0].text, maxWidth: CGFloat(args[1].asDouble ?? 292))
        }
        return FormulaScreen(libraries: libraries)
    }

    public static func makeButtonEditor(
        context: any AccountContextProtocol,
        button: ButtonRef,
        isBlockPill: Bool,
        showsDelete: Bool
    ) -> ButtonEditorScreen {
        let session = ButtonEditorSession(context: context, button: button)
        let draft = ChatRichTextButtonDraft(action: button.action)
        let actionKind: String
        let actionText: String
        let profileId: String
        switch button.action {
        case let .url(value):
            actionKind = "url"
            actionText = value
            profileId = ""
        case let .copyText(value):
            actionKind = "copyText"
            actionText = value
            profileId = ""
        case .userProfile:
            actionKind = "userProfile"
            actionText = ""
            profileId = draft.profileId.map { String($0.toInt64()) } ?? ""
        case .disabled:
            actionKind = "disabled"
            actionText = ""
            profileId = ""
        case .unsupported:
            actionKind = "unsupported"
            actionText = ""
            profileId = ""
        }
        let style: String
        if button.isLink {
            style = "link"
        } else {
            switch button.color {
            case .none: style = "none"
            case .some(.primary): style = "primary"
            case .some(.danger): style = "danger"
            case .some(.success): style = "success"
            }
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.richTextEditor])
        libraries.implementSource("richTextEditor.buttonProfileName") { args, _, update in
            let raw = args.first?.text ?? ""
            guard let value = Int64(raw),
                  let peerId = ChatRichTextButtonDraft(action: .userProfile(peerId: value)).profileId,
                  let context = session.context else {
                update(.string(""))
                return {}
            }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> deliverOnMainQueue).start(next: { [weak weakSession = session] peer in
                guard let weakSession, weakSession.isOpen, let peer else { return }
                update(.string(peer._asPeer().displayTitle))
            })
            session.peerDisposable.set(disposable)
            return { [weak weakSession = session] in
                disposable.dispose()
                weakSession?.peerDisposable.set(nil)
            }
        }
        libraries.implementAction("richTextEditor.pickButtonUser") { args, call in
            guard args.count == 2, let version = args[1].asInt, let context = session.context else { return }
            let event = args[0].text
            _ = context.window.makeFirstResponder(nil)
            session.pickerDisposable.set((ChatNavigationHooks.shared.selectRichTextButtonUser(context, L.richTextEditor.windowControllerChooseUser)
                |> deliverOnMainQueue).start(next: { [weak weakSession = session] peer in
                guard let weakSession, weakSession.isOpen, let user = peer as? TelegramUser else { return }
                var check = ChatRichTextButtonDraft(action: .userProfile(peerId: 0))
                check.selectUser(id: user.id, name: user.displayTitle)
                guard let validId = check.profileId else { return }
                weakSession.peerDisposable.set(nil)
                call.send(event, [.int(version), .string(String(validId.toInt64())), .string(user.displayTitle)])
            }))
        }
        libraries.implementAction("richTextEditor.cancelButtonUserPick") { _, _ in
            _ = session.context?.window.makeFirstResponder(nil)
            session.pickerDisposable.set(nil)
            session.peerDisposable.set(nil)
        }
        libraries.implement("richTextEditor.validateButtonURL") { args in
            guard let raw = args.first?.text, let validated = RichTextEditorCoordinator.validatedButtonURL(raw) else {
                return .null
            }
            return .string(validated)
        }
        let state: [String: Value] = [
            "label": .string(button.labelText),
            "actionKind": .string(actionKind),
            "actionText": .string(actionText),
            "profileId": .string(profileId),
            "pickedProfileName": .string(""),
            "style": .string(style),
            "isBlockPill": .bool(isBlockPill),
            "showsDelete": .bool(showsDelete),
        ]
        return ButtonEditorScreen(
            state: state,
            libraries: libraries,
            media: { element, _ in
                guard element.style.image.hasPrefix(buttonPreviewPrefix) else { return nil }
                return RichTextButtonPreviewControl(session: session)
            },
            mediaMeasure: { element, width in
                guard let spec = parseButtonPreviewSpec(element.style.image),
                      let layout = session.layout(spec: spec, width: width) else { return nil }
                return CGSize(width: width, height: ceil(layout.height))
            },
            apply: { result in
                guard case let .record(fields) = result else { return nil }
                var updated = button
                let newLabel = fields["label"]?.asString ?? button.labelText
                if newLabel != button.labelText {
                    updated.label = newLabel.isEmpty ? [] : [TextRun(text: newLabel)]
                }
                let kind = fields["actionKind"]?.asString ?? actionKind
                switch kind {
                case "url":
                    updated.action = .url(fields["actionText"]?.asString ?? "")
                case "copyText":
                    updated.action = .copyText(fields["actionText"]?.asString ?? "")
                case "userProfile":
                    if let raw = fields["profileId"]?.asString, let intId = Int64(raw),
                       let valid = ChatRichTextButtonDraft(action: .userProfile(peerId: intId)).profileId {
                        updated.action = .userProfile(peerId: valid.toInt64())
                    }
                case "disabled":
                    updated.action = .disabled
                default:
                    updated.action = button.action
                }
                switch fields["style"]?.asString ?? style {
                case "none":
                    updated.color = nil
                    updated.isLink = false
                case "primary":
                    updated.color = .primary
                    updated.isLink = false
                case "danger":
                    updated.color = .danger
                    updated.isLink = false
                case "success":
                    updated.color = .success
                    updated.isLink = false
                case "link":
                    updated.isLink = true
                default:
                    break
                }
                return updated
            },
            onClose: {
                session.close()
            }
        )
    }

    struct ButtonPreviewSpec: Equatable {
        let actionKind: String
        let style: String
        let label: String
    }

    static func parseButtonPreviewSpec(_ name: String) -> ButtonPreviewSpec? {
        guard name.hasPrefix(buttonPreviewPrefix) else { return nil }
        let rest = name.dropFirst(buttonPreviewPrefix.count)
        let parts = rest.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return ButtonPreviewSpec(actionKind: String(parts[0]), style: String(parts[1]), label: String(parts[2]))
    }

    static func webpage(_ page: InstantPage) -> TelegramMediaWebpage {
        TelegramMediaWebpage(
            webpageId: MediaId(namespace: 0, id: 0),
            content: .Loaded(TelegramMediaWebpageLoadedContent(
                url: "", displayUrl: "", hash: 0, type: nil,
                websiteName: nil, title: nil, text: nil,
                embedUrl: nil, embedType: nil, embedSize: nil, duration: nil,
                author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
                image: nil, file: nil, story: nil, attributes: [],
                instantPage: page
            ))
        )
    }
}
