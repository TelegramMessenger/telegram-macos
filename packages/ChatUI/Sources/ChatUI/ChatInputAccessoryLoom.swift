import Cocoa
import Postbox
import TelegramCore
import TGUIKit
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import Localization
import MessageUtils
import FoundationUtils
import FeatureNavigation
import InputDataUI
import LocalAnimations
import LoomCore
import LoomTelegram
import LoomUI
import ChatHistoryModel
import InlineStickerLayer
import InputView

final class ChatInputAccessoryLoomHost {
    private final class Images: LoomImageSource {
        var dismiss: CGImage?
        var line: CGImage?
        var quote: CGImage?
        var poll: CGImage?
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        weak var context: (any AccountContextProtocol)?
        weak var thumbs: ChatInputAccessoryThumbs?

        func handles(_ name: String) -> Bool {
            name.hasPrefix("chatAccessory:")
        }

        func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
            guard let emoji = emojis[id], let context else { return nil }
            return ChatInputAccessoryEmoji(emoji: emoji, size: size, color: NSColor(cgColor: tint) ?? theme.colors.text, context: context)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            if name.hasPrefix(ChatInputAccessoryThumbSpec.prefix) {
                return thumbs?.load(name, scale: scale, update: update)
            } else if name.hasPrefix("chatAccessory:line:") {
                update(line, false)
            } else if name.hasPrefix("chatAccessory:quote:") {
                update(quote, false)
            } else if name.hasPrefix("chatAccessory:poll:") {
                update(poll, false)
            } else {
                update(dismiss, false)
            }
            return nil
        }
    }

    final class Actions {
        var tap: (() -> Void)?
        var dismiss: (() -> Void)?
        var menu: (() -> ContextMenu?)?
        var legacyMenu: (([ContextMenuItem]) -> Void)?
        let picks = LoomContextMenuRecords.Picks(keepsIdsUnique: true)
        var menuColor: NSColor?
    }

    let screen: ChatInputPartScreen
    let actions: Actions
    private let images: Images
    private let thumbs: ChatInputAccessoryThumbs
    private let hostText: ChatInputAccessoryHostText
    private var preparation: Preparation
    private var last: Value

    private struct Update {
        let size: NSSize
        let dismiss: CGImage?
        let hasTap: Bool
        let model: ChatAccessoryModel?
        let label: String
        let progress: ChatInputAccessoryLoomProgress?
        let appearance: Appearance
        let publishActions: (() -> Void)?
    }

    private var publishing = false
    private var pending: Update?
    var relaxedEligibility = false

    var view: NSView { screen.view }
    var draws: Bool { preparation.draws }

    var backingScale: CGFloat {
        screen.presenter?.view.window?.backingScaleFactor ?? view.window?.backingScaleFactor ?? System.backingScale
    }

    init?(context: any AccountContextProtocol, size: NSSize, dismiss: CGImage?, hasTap: Bool, model: ChatAccessoryModel?, label: String, progress: ChatInputAccessoryLoomProgress? = nil, scale: CGFloat, configureActions: ((Actions) -> Void)? = nil) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let actions = Actions()
        actions.menuColor = appAppearance.presentation.colors.text
        configureActions?(actions)
        let images = Images()
        images.context = context
        let thumbs = ChatInputAccessoryThumbs()
        thumbs.context = context
        images.thumbs = thumbs
        let libraries = LoomLibraries([LoomTelegramLibraries.chatAccessory])
        libraries.implementAction("chatAccessory.tap") { [weak actions] _, _ in
            actions?.tap?()
        }
        libraries.implementAction("chatAccessory.dismiss") { [weak actions] _, _ in
            actions?.dismiss?()
        }
        libraries.implementAction("chatAccessory.pick") { [weak actions] args, _ in
            guard let id = args.first else { return }
            actions?.picks.pick(id)
        }
        libraries.implement("chatAccessory.menu") { [weak actions] _ in
            guard let actions, let menu = actions.menu?() else { return .list([]) }
            if let records = LoomContextMenuRecords.records(menu, picks: actions.picks, color: actions.menuColor ?? theme.colors.text) {
                return records
            }
            actions.legacyMenu?(menu.contextItems)
            return .list([])
        }
        let hostText = ChatInputAccessoryHostText()
        let palette = (environment.tracksTheme ? environment.refreshTheme() : environment.context).theme.identity
        var preparation = Preparation()
        let (value, _, _) = preparation.prepare(size: size, dismiss: dismiss, hasTap: hasTap, model: model, label: label, progress: progress, scale: scale, palette: palette, hostText: hostText, images: images, thumbs: thumbs, last: .null)
        let frame = NSRect(origin: .zero, size: size)
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.accessory", bundle: .module), environment: environment, account: nil, frame: frame, state: ["acc": value], libraries: libraries, images: images, media: { [weak thumbs] element, _ in thumbs?.control(element) }, automaticallyUpdatesAppearance: false) else { return nil }
        hostText.publish()
        self.screen = screen
        self.hostText = hostText
        self.actions = actions
        self.images = images
        self.thumbs = thumbs
        self.preparation = preparation
        self.last = value
        actions.legacyMenu = { [weak screen] items in
            screen?.menuView?.showMenu(items)
        }
    }

    private struct ContentKey: Equatable {
        let model: ObjectIdentifier
        let header: ChatInputAccessoryHostText.Measurement?
        let message: ChatInputAccessoryHostText.Measurement?
        let size: NSSize
        let scale: CGFloat
        let palette: Int
        let thumb: String?
    }

    private struct Preparation {
        private var lastSize: NSSize?
        private var lastHasTap = false
        private var lastContent: ContentKey?
        private var lastLabel: String?
        private var lastProgress: ChatInputAccessoryLoomProgress?
        private var content: Value = .string("")
        private var thumb: ChatInputAccessoryThumbSpec?
        private(set) var draws = false

        mutating func prepare(size: NSSize, dismiss: CGImage?, hasTap: Bool, model: ChatAccessoryModel?, label: String, progress: ChatInputAccessoryLoomProgress?, scale: CGFloat, palette: Int, hostText: ChatInputAccessoryHostText, images: Images, thumbs: ChatInputAccessoryThumbs, last: Value, relaxed: Bool = false) -> (value: Value, changed: Bool, replacedContent: Bool) {
            let spec = model.flatMap(ChatInputAccessoryLoomContent.thumb)
            let key = model.map {
                ContentKey(model: ObjectIdentifier($0), header: $0.header.map(ChatInputAccessoryHostText.Measurement.init), message: $0.message.map(ChatInputAccessoryHostText.Measurement.init), size: $0.size, scale: scale, palette: palette, thumb: spec?.name)
            }
            let contentChanged = lastContent != key || !hostText.isCurrent
            if lastSize == size, lastHasTap == hasTap, images.dismiss === dismiss, !contentChanged, lastLabel == label, lastProgress == progress {
                return (last, false, false)
            }
            lastSize = size
            lastHasTap = hasTap
            lastLabel = label
            lastProgress = progress
            if contentChanged {
                hostText.begin()
                lastContent = key
                if let model, ChatInputAccessoryLoomContent.eligible(model, relaxed: relaxed) {
                    thumb = spec
                    thumbs.prepare(spec)
                    let built = ChatInputAccessoryLoomContent.make(model, scale: scale, hostText: hostText, palette: palette)
                    images.line = built.line
                    images.quote = model.quoteIcon
                    images.poll = (model as? ReplyModel)?.pollIcon
                    images.emojis = built.emojis
                    content = built.value
                    draws = true
                } else {
                    images.line = nil
                    images.quote = nil
                    images.poll = nil
                    images.emojis = [:]
                    thumb = nil
                    thumbs.prepare(nil)
                    content = .string("")
                    draws = false
                }
            }
            let changedImage = images.dismiss !== dismiss
            images.dismiss = dismiss
            let imageSize = dismiss?.systemSize ?? .zero
            let name = dismiss.map { "chatAccessory:dismiss:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
            let value: Value = .record(LoomRecord([
                "width": .double(Double(size.width)),
                "height": .double(Double(size.height)),
                "dismiss": .string(name),
                "dismissX": .double(Double(size.width - imageSize.width - 6)),
                "dismissY": .double(Double(round((size.height - imageSize.height) / 2))),
                "dismissW": .double(Double(imageSize.width)),
                "dismissH": .double(Double(imageSize.height)),
                "hasTap": .bool(hasTap),
                "dismissLabel": .string(label),
                "content": content,
                "thumb": .string(thumb?.name ?? ""),
                "thumbX": .double(Double(thumb?.frame.minX ?? 0)),
                "thumbY": .double(Double(thumb?.frame.minY ?? 0)),
                "progress": ChatInputAccessoryLoomContent.progress(progress),
            ]))
            return (value, changedImage || value != last, contentChanged)
        }
    }

    @discardableResult
    func update(size: NSSize, dismiss: CGImage?, hasTap: Bool, model: ChatAccessoryModel?, label: String, progress: ChatInputAccessoryLoomProgress? = nil,
                appearance: Appearance = appAppearance, publishActions: (() -> Void)? = nil) -> Bool {
        pending = Update(size: size, dismiss: dismiss, hasTap: hasTap, model: model, label: label, progress: progress, appearance: appearance, publishActions: publishActions)
        guard !publishing else { return draws }
        publishing = true
        defer { publishing = false }
        while let update = pending {
            pending = nil
            apply(update)
        }
        return draws
    }

    private func apply(_ update: Update) {
        let scale = backingScale
        var replacedContent = false
        screen.performPresentationUpdate(appearance: update.appearance) { theme in
            let (value, changed, replaced) = preparation.prepare(size: update.size, dismiss: update.dismiss, hasTap: update.hasTap, model: update.model, label: update.label, progress: update.progress, scale: scale, palette: theme.identity, hostText: hostText, images: images, thumbs: thumbs, last: last, relaxed: relaxedEligibility)
            replacedContent = replaced
            actions.menuColor = update.appearance.presentation.colors.text
            update.publishActions?()
            if view.frame.size != update.size {
                view.frame = NSRect(origin: .zero, size: update.size)
            }
            if changed {
                last = value
                _ = screen.handle("update", [value])
            }
        }
        if replacedContent { hostText.publish() }
    }

}

enum ChatInputAccessoryLoomContent {
    static func drawsText(_ layout: TextViewLayout?) -> Bool {
        guard let layout else { return true }
        guard layout.toolTipRects.isEmpty, !layout.hasBlock, layout.maskBlockImage.1 == nil, plainQuotes(layout.attributedString) else { return false }
        return layout.embeddedItems.allSatisfy { item in
            guard let sticker = item.value as? InlineStickerItem, case .attribute = sticker.source else { return false }
            return true
        }
    }

    static func plainQuotes(_ text: NSAttributedString) -> Bool {
        var plain = true
        text.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard let quote = value as? TextViewBlockQuoteData else { return }
            if quote.isCode || quote.header != nil || quote.collapsable {
                plain = false
                stop.pointee = true
            }
        }
        return plain
    }

    static func quote(_ data: TextViewBlockQuoteData) -> Value {
        var record: [String: Value] = [
            "id": .string("\(data.id)"),
            "color": .string(color(data.colors.main)),
            "icon": .string("icon.quote"),
            "space": .double(Double(data.space)),
        ]
        if let secondary = data.colors.secondary { record["secondary"] = .string(color(secondary)) }
        if let tertiary = data.colors.tertiary { record["tertiary"] = .string(color(tertiary)) }
        return .record(LoomRecord(record))
    }

    static func eligible(_ model: ChatAccessoryModel, relaxed: Bool = false) -> Bool {
        if let reply = model as? ReplyModel {
            guard type(of: model) == ReplyModel.self, relaxed || !reply.replyIsCopyProtected else { return false }
        } else {
            let kind = type(of: model)
            guard kind == ForwardPanelModel.self || kind == EditMessageModel.self || kind == ChatUrlPreviewModel.self || kind == SuggestPostPanelModel.self else { return false }
        }
        guard !model.isSummarize, model.shimm.1 == nil, relaxed || (drawsText(model.header) && drawsText(model.message)) else { return false }
        let presentation = model.presentation
        return model.modelType == .classic && model.drawLine && !model.isSideAccessory && presentation.pattern == nil && presentation.giftEmojiFileId == nil && presentation.background.alphaComponent == 0 && model.header != nil && model.message != nil
    }

    static func thumb(_ model: ChatAccessoryModel) -> ChatInputAccessoryThumbSpec? {
        guard model.updatedMedia != nil else { return nil }
        return ChatInputAccessoryThumbSpec.make(model)
    }

    static func progress(_ progress: ChatInputAccessoryLoomProgress?) -> Value {
        guard let progress else { return .string("") }
        switch progress.state {
        case .none:
            return .string("")
        case .loading:
            return .record(LoomRecord([
                "kind": .string("loading"),
                "color": .string(color(progress.text)),
                "value": .double(0),
            ]))
        case let .progress(value):
            return .record(LoomRecord([
                "kind": .string("radial"),
                "color": .string(color(progress.accent)),
                "value": .double(Double(value)),
            ]))
        }
    }

    static func color(_ color: NSColor) -> String {
        color.loomDeviceRGBHex(uppercase: false, fallback: "text")
    }

    static func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    static func spans(_ text: NSAttributedString, emojis: inout [String: TextInputTextCustomEmojiAttribute]) -> Value {
        var out: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? .normal(.text)
            let fg = attrs[.foregroundColor] as? NSColor ?? .black
            var span: [String: Value] = [
                "text": .string(text.attributedSubstring(from: range).string),
                "size": .double(Double(font.pointSize)),
                "weight": .string(weight(font)),
                "color": .string(color(fg)),
            ]
            if font.fontDescriptor.symbolicTraits.contains(.italic) { span["italic"] = .bool(true) }
            if font.fontDescriptor.symbolicTraits.contains(.monoSpace) { span["mono"] = .bool(true) }
            if let value = attrs[.strikethroughStyle] as? Int, value != 0 { span["strike"] = .bool(true) }
            if let value = attrs[.underlineStyle] as? Int, value != 0 { span["underline"] = .bool(true) }
            if attrs[TextInputAttributes.spoiler] != nil { span["spoiler"] = .bool(true) }
            if let data = attrs[TextInputAttributes.quote] as? TextViewBlockQuoteData { span["quote"] = quote(data) }
            if let sticker = attrs[TextInputAttributes.embedded] as? InlineStickerItem, case let .attribute(emoji) = sticker.source {
                let id = "chatAccessory:emoji:\(emoji.fileId)"
                emojis[id] = emoji
                span["emoji"] = .string(id)
            }
            out.append(.record(LoomRecord(span)))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }

    static func lineImage(_ model: ChatAccessoryModel, height: CGFloat, scale: CGFloat) -> CGImage? {
        let colors = model.presentation.colors
        let size = NSMakeSize(2, max(1, height))
        let context = DrawingContext(size: size, scale: scale, clear: true)
        context.withFlippedContext { ctx in
            drawBlockQuoteLine(ctx: ctx, blockFrame: CGRect(origin: .zero, size: CGSize(width: 3, height: size.height)), radius: 3, lineWidth: 3, tintColor: colors.main, secondaryTintColor: colors.secondary, tertiaryTintColor: colors.tertiary)
        }
        return context.generateImage()
    }

    static func make(_ model: ChatAccessoryModel, scale: CGFloat, hostText: ChatInputAccessoryHostText, palette: Int) -> (value: Value, line: CGImage?, emojis: [String: TextInputTextCustomEmojiAttribute]) {
        guard let header = model.header, let message = model.message else { return (.string(""), nil, [:]) }
        var emojis: [String: TextInputTextCustomEmojiAttribute] = [:]
        let x = model.leftInset + 10
        let headerY = model.topOffset + 2
        let lineHeight = model.size.height - model.topOffset
        let line = lineImage(model, height: lineHeight, scale: scale)
        let quote = model.quoteIcon
        let poll = (model as? ReplyModel)?.pollIcon
        let pollSize = poll?.backingSize ?? .zero
        let messageY = headerY + header.layoutSize.height
        let cutoutX: CGFloat = model.updatedMedia != nil && model.cutout?.topLeft != nil ? (message.lines.first?.frame.minX ?? 0) : 0
        let pollY = messageY + floor((message.layoutSize.height - pollSize.height) / 2 * scale) / scale + 1
        let id = UInt(bitPattern: ObjectIdentifier(model).hashValue)
        let headerWidth = header.layoutSize.width
        let messageWidth = max(0, (message.hasBlockQuotes ? min(message.layoutSize.width, message.constrainedWidth) : message.layoutSize.width) - cutoutX)
        let headerSpans = hostText.span("header", layout: header, width: headerWidth, palette: palette)
            ?? spans(header.attributedString, emojis: &emojis)
        let messageSpans = hostText.span("message", layout: message, width: messageWidth, palette: palette)
            ?? spans(message.attributedString, emojis: &emojis)
        let fields: [String: Value] = [
            "line": .string("chatAccessory:line:\(id):\(Int(lineHeight * scale))"),
            "lineX": .double(10),
            "lineY": .double(Double(model.topOffset)),
            "lineH": .double(Double(lineHeight)),
            "header": headerSpans,
            "headerX": .double(Double(x + model.mediaInset)),
            "headerY": .double(Double(headerY)),
            "headerW": .double(Double(headerWidth)),
            "message": messageSpans,
            "messageX": .double(Double(x + cutoutX + (poll != nil ? pollSize.width + 4 : 0))),
            "messageY": .double(Double(messageY)),
            "poll": .string(poll.map { "chatAccessory:poll:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""),
            "pollX": .double(Double(x + model.mediaInset)),
            "pollY": .double(Double(pollY)),
            "pollW": .double(Double(pollSize.width)),
            "pollH": .double(Double(pollSize.height)),
            "messageW": .double(Double(messageWidth)),
            "quote": .string(quote.map { "chatAccessory:quote:\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""),
            "quoteX": .double(Double(10 + model.size.width - (quote?.backingSize.width ?? 0) - 2)),
            "quoteY": .double(2),
            "quoteW": .double(Double(quote?.backingSize.width ?? 0)),
            "quoteH": .double(Double(quote?.backingSize.height ?? 0)),
            "label": .string([header.attributedString.string, message.attributedString.string].filter { !$0.isEmpty }.joined(separator: ". ")),
        ]
        return (.record(LoomRecord(fields)), line, emojis)
    }
}

struct ChatInputAccessoryLoomProgress: Equatable {
    let state: EditStateLoading
    let text: NSColor
    let accent: NSColor
}

final class ChatInputAccessoryEmoji: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private let context: any AccountContextProtocol

    var layer: CALayer { sticker }

    init(emoji: TextInputTextCustomEmojiAttribute, size: CGSize, color: NSColor, context: any AccountContextProtocol) {
        self.context = context
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: emoji, size: size, textColor: color)
        sticker.isPlayable = false
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && !context.isLite(.emoji)
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }
}

struct ChatInputAccessoryDismissals {
    let forward: () -> Void
    let reply: () -> Void
    let edit: () -> Void
    let urlPreview: () -> Void
    let suggestPost: () -> Void

    static func make(_ chatInteraction: ChatInteraction) -> ChatInputAccessoryDismissals {
        ChatInputAccessoryDismissals(forward: { [weak chatInteraction] in
            chatInteraction?.update({$0.updatedInterfaceState({$0.withoutForwardMessages()})})
        }, reply: { [weak chatInteraction] in
            chatInteraction?.update({$0.updatedInterfaceState({$0.withUpdatedReplyMessageId(nil).withUpdatedDismissedForceReplyId($0.replyMessageId?.messageId)})})
        }, edit: { [weak chatInteraction] in
            chatInteraction?.cancelEditing(userInitiated: true)
        }, urlPreview: { [weak chatInteraction] in
            chatInteraction?.update({ state -> ChatPresentationInterfaceState in
                return state.updatedInterfaceState({$0.withUpdatedEffectiveComposeDisableUrlPreview(state.urlPreview?.0)})
            })
        }, suggestPost: { [weak chatInteraction] in
            chatInteraction?.update({ state -> ChatPresentationInterfaceState in
                return state.updatedInterfaceState({$0.withUpdatedSuggestPost(nil).withoutEditMessage()})
            })
        })
    }
}

struct ChatInputAccessoryResolution {
    var model: ChatAccessoryModel?
    var tap: (() -> Void)?
    var dismiss: (() -> Void)?
    var menu: (() -> ContextMenu?)?
    var editLoading: EditStateLoading?
}

enum ChatInputAccessoryResolver {
    static func keys(_ state: ChatPresentationInterfaceState) -> [ChatInputAccessoryPanelKey]? {
        var availableKeys: [ChatInputAccessoryPanelKey] = []
        if state.interfaceState.suggestPost != nil {
            availableKeys.append(.suggestPost)
        } else {
            if let preview = state.urlPreview, state.interfaceState.effectiveComposeDisableUrlPreview != preview.0,
               let peer = state.peer, !peer.webUrlRestricted {
                availableKeys.append(.urlPreview(preview.0, state.interfaceState.editState?.message.id))
            }
            if let edit = state.interfaceState.editState {
                availableKeys.append(.edit(edit.message.id))
            }
            if !state.interfaceState.forwardMessages.isEmpty && !state.interfaceState.forwardMessageIds.isEmpty {
                availableKeys.append(.forward(state.interfaceState.forwardMessageIds))
            }
            if let reply = state.interfaceState.replyMessageId {
                availableKeys.append(.reply(reply.messageId))
            }
        }
        switch state.state {
        case .normal, .editing, .recording: return availableKeys
        default: return nil
        }
    }

    static func isVisible(_ state: ChatPresentationInterfaceState) -> Bool {
        switch state.state {
        case .normal, .editing, .recording: return true
        default: return false
        }
    }

    static func resolve(key selectedPanel: ChatInputAccessoryPanelKey?, state: ChatPresentationInterfaceState, context: any AccountContextProtocol, chatInteraction: ChatInteraction, dismissals: ChatInputAccessoryDismissals, presentation: @escaping () -> ChatPresentationInterfaceState?) -> ChatInputAccessoryResolution {
        var result = ChatInputAccessoryResolution()
        if selectedPanel?.kind == .suggestPost, let data = state.interfaceState.suggestPost {
            result.model = AppActions.perform(.chatInputMakeSuggestPostPanelModel, context, data) ?? ChatAccessoryModel(context: context)
            result.dismiss = dismissals.suggestPost
            result.tap = { [weak chatInteraction] in
                chatInteraction?.editPostSuggestion(data)
            }
            result.menu = {
                return nil
            }
        } else if selectedPanel?.kind == .urlPreview, let urlPreview = state.urlPreview {
            result.model = AppActions.perform(.chatInputMakeUrlPreviewModel, context, (urlPreview.1, urlPreview.0)) ?? ChatAccessoryModel(context: context)
            result.dismiss = dismissals.urlPreview

            let toggleLinkPosition:(Bool)->Void = { [weak chatInteraction] below in
                chatInteraction?.update {
                    $0.updatedInterfaceState {
                        $0.withUpdatedLinkBelowMessage(below)
                    }
                }
            }
            let toggleLinkSize:(Bool)->Void = { [weak chatInteraction] big in
                chatInteraction?.update {
                    $0.updatedInterfaceState {
                        $0.withUpdatedLargeMedia(big)
                    }
                }
            }
            let removePreview = dismissals.urlPreview

            result.menu = {
                let menu = ContextMenu()
                menu.addItem(ContextMenuItem(L.chatInput.editLinkAboveTheMessage, handler: {
                    toggleLinkPosition(false)
                }, itemImage: state.interfaceState.linkBelowMessage ? nil : MenuAnimation.menu_check_selected.value))

                menu.addItem(ContextMenuItem(L.chatInput.editLinkBelowTheMessage, handler: {
                    toggleLinkPosition(true)
                }, itemImage: !state.interfaceState.linkBelowMessage ? nil : MenuAnimation.menu_check_selected.value))

                if let urlPreview = presentation()?.urlPreview {
                    switch urlPreview.1.content {
                    case let .Loaded(content):
                        if let defaultValue = content.isMediaLargeByDefault {
                            menu.addItem(ContextSeparatorItem())

                            let value = state.interfaceState.largeMedia ?? defaultValue

                            menu.addItem(ContextMenuItem(L.chatInput.editLinkLargerMedia, handler: {
                                toggleLinkSize(true)
                            }, itemImage: value ? MenuAnimation.menu_check_selected.value : nil))

                            menu.addItem(ContextMenuItem(L.chatInput.editLinkSmallerMedia, handler: {
                                toggleLinkSize(false)
                            }, itemImage: !value ? MenuAnimation.menu_check_selected.value : nil))
                        }
                    default:
                        break
                    }
                }

                menu.addItem(ContextSeparatorItem())

                menu.addItem(ContextMenuItem(L.chatInput.editLinkRemovePreview, handler: {
                    removePreview()
                }, itemMode: .destruct, itemImage: MenuAnimation.menu_delete.value))

                return menu
            }
        } else if selectedPanel?.kind == .edit, let editState = state.interfaceState.editState {
            result.model = AppActions.perform(.chatInputMakeEditMessageModel, context, editState) ?? ChatAccessoryModel(context: context)
            result.editLoading = editState.loadingState
            result.dismiss = dismissals.edit

            result.menu = { [weak chatInteraction] in
                let menu = ContextMenu()

                if !editState.message.media.isEmpty {
                    menu.addItem(ContextMenuItem(editState.invertMedia ? L.previewSender.moveTextDown : L.previewSender.moveTextUp, handler: {
                        chatInteraction?.update {
                            $0.updatedInterfaceState {
                                $0.updatedEditState {
                                    $0?.withUpdatedInvertMedia(!editState.invertMedia)
                                }
                            }
                        }
                    }, itemImage: editState.invertMedia ? MenuAnimation.menu_sort_down.value : MenuAnimation.menu_sort_up.value))
                }
                if !editState.message.media.isEmpty, editState.addedMedia {
                    menu.addItem(ContextMenuItem(L.previewSender.removeMedia, handler: {
                        chatInteraction?.update {
                            $0.updatedInterfaceState {
                                $0.updatedEditState { value in
                                    if let value = value {
                                        return .init(message: value.message.withUpdatedMedia([]), disableUrlPreview: value.disableUrlPreview)
                                    } else {
                                        return nil
                                    }
                                }
                            }
                        }
                    }, itemImage: MenuAnimation.menu_clear_history.value))
                }

                return menu
            }
        } else if selectedPanel?.kind == .forward {
            let hasRichText = state.interfaceState.forwardMessages.contains(where: { message in
                message.attributes.contains(where: { $0 is RichTextMessageAttribute })
            })
            let lockHideSender = hasRichText && !context.isPremium
            if lockHideSender, state.interfaceState.hideSendersName {
                Queue.mainQueue().justDispatch { [weak chatInteraction] in
                    chatInteraction?.update {
                        $0.updatedInterfaceState { $0.withUpdatedHideSendersName(false, saveTempValue: false) }
                    }
                }
            }
            result.model = AppActions.perform(.chatInputMakeForwardPanelModel, context, (state.interfaceState.forwardMessages, lockHideSender ? false : state.interfaceState.hideSendersName)) ?? ChatAccessoryModel(context: context)

            let anotherAction = { [weak chatInteraction] in
                guard let context = chatInteraction?.interactionContext else {
                    return
                }
                let fwdMessages = state.interfaceState.forwardMessages
                if let modal = AppActions.perform(.chatInputMakeForwardMessagesModal, context, fwdMessages) ?? nil {
                    showModal(with: modal, for: context.window)
                }
                delay(0.15, closure: {
                    chatInteraction?.update({$0.updatedInterfaceState({$0.withoutForwardMessages()})})
                })
            }
            let setHideAction:(Bool)->Void = { [weak chatInteraction] hide in
                guard let chatInteraction else { return }
                if hide, lockHideSender {
                    showModalText(for: context.window, text: L.chatInputAccessory.hideSenderPremium, callback: { _ in
                        AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .aiCompose, true, nil, nil))
                    })
                    return
                }
                chatInteraction.update {
                    $0.updatedInterfaceState {
                        $0.withUpdatedHideSendersName(hide, saveTempValue: true)
                    }
                }
            }
            let setHideCaption:(Bool)->Void = { [weak chatInteraction] hide in
                chatInteraction?.update {
                    $0.updatedInterfaceState { current in
                        var current = current
                        current = current.withUpdatedHideCaption(hide)
                        if current.tempSenderName == nil {
                            current = current.withUpdatedHideSendersName(hide, saveTempValue: false)
                        }
                        return current
                    }
                }
            }

            result.menu = {
                var items:[ContextMenuItem] = []

                let authors = state.interfaceState.forwardMessages.compactMap { $0.author?.id }.uniqueElements.count

                let hideSendersName = lockHideSender ? false : state.interfaceState.hideSendersName

                items.append(ContextMenuItem(L.chat.alertForwardActionShow1(authors), handler: {
                    setHideAction(false)
                }, itemImage: !hideSendersName ? MenuAnimation.menu_check_selected.value : nil))

                items.append(ContextMenuItem(L.chat.alertForwardActionHide1(authors), handler: {
                    setHideAction(true)
                }, itemImage: hideSendersName ? MenuAnimation.menu_check_selected.value : nil))

                items.append(ContextSeparatorItem())

                let messagesWithCaption = state.interfaceState.forwardMessages.filter {
                    !$0.text.isEmpty && $0.anyMedia != nil
                }.count

                if messagesWithCaption > 0 {

                    items.append(ContextMenuItem(L.chat.alertForwardActionShowCaption(messagesWithCaption), handler: {
                        setHideCaption(false)
                    }, itemImage: !state.interfaceState.hideCaptions ? MenuAnimation.menu_check_selected.value : nil))

                    items.append(ContextMenuItem(L.chat.alertForwardActionHideCaption(messagesWithCaption), handler: {
                        setHideCaption(true)
                    }, itemImage: state.interfaceState.hideCaptions ? MenuAnimation.menu_check_selected.value : nil))

                    items.append(ContextSeparatorItem())

                }
                if let peer = state.peer, !peer.isCopyProtected(cachedData: state.cachedData) {
                    items.append(ContextMenuItem(L.chat.alertForwardActionAnother, handler: anotherAction, itemImage: MenuAnimation.menu_replace.value))
                }

                let menu = ContextMenu()
                for item in items {
                    menu.addItem(item)
                }
                return menu

            }

            result.dismiss = dismissals.forward
        } else if selectedPanel?.kind == .reply, let replyMessageId = state.interfaceState.replyMessageId {
            result.model = ReplyModel(message: nil, replyMessageId: replyMessageId.messageId, context: chatInteraction.interactionContext, replyMessage: state.interfaceState.replyMessage, quote: replyMessageId.quote, innerSubject: replyMessageId.innerSubject, dismissReply: dismissals.reply, forceClassic: true)
            result.dismiss = dismissals.reply

            result.tap = { [weak chatInteraction] in
                chatInteraction?.focusMessageId(nil, .init(messageId: replyMessageId.messageId, quote: replyMessageId.quote), .CenterEmpty)
            }

            result.menu = { [weak chatInteraction] in
                let menu = ContextMenu()
                if let peer = state.peer, !peer.isCopyProtected(cachedData: state.cachedData) {
                    menu.addItem(ContextMenuItem(L.chatInput.replyReplyToAnother, handler: {
                        chatInteraction?.replyToAnother(replyMessageId, true)
                    }, itemImage: MenuAnimation.menu_replace.value))
                }
                return menu
            }
        }
        return result
    }

    static func matches(key: ChatInputAccessoryPanelKey, state: ChatPresentationInterfaceState, current: ChatPresentationInterfaceState) -> Bool {
        switch key {
        case .suggestPost:
            return current.interfaceState.suggestPost == state.interfaceState.suggestPost
        case .urlPreview(let url, let edit):
            return current.urlPreview?.0 == url && current.interfaceState.editState?.message.id == edit
        case .edit:
            return current.interfaceState.editState == state.interfaceState.editState
        case .forward(let ids):
            return current.interfaceState.forwardMessageIds == ids
        case .reply:
            return current.interfaceState.replyMessageId == state.interfaceState.replyMessageId
        }
    }

    static func guardMenuItems(_ items: [NSMenuItem], matchesTarget: @escaping () -> Bool) {
        for item in items {
            if let submenu = item.submenu { guardMenuItems(submenu.items, matchesTarget: matchesTarget) }
            guard let item = item as? ContextMenuItem, let action = item.handler else { continue }
            item.handler = { if matchesTarget() { action() } }
        }
    }

    static func guarded(key: ChatInputAccessoryPanelKey?, state: ChatPresentationInterfaceState, menu build: (() -> ContextMenu?)?, dismiss: (() -> Void)?, current: @escaping () -> ChatPresentationInterfaceState?) -> (menu: (() -> ContextMenu?)?, dismiss: (() -> Void)?) {
        let matchesTarget = { () -> Bool in
            guard let current = current(), let key else { return false }
            return matches(key: key, state: state, current: current)
        }
        let menu: (() -> ContextMenu?)?
        if key != nil, let build {
            menu = {
                guard let menu = build() else { return nil }
                if key?.kind != .reply { guardMenuItems(menu.items, matchesTarget: matchesTarget) }
                return menu
            }
        } else {
            menu = nil
        }
        let guardedDismiss = dismiss.map { action in
            { if matchesTarget() { action() } }
        }
        return (menu, guardedDismiss)
    }
}

final class ChatInputAccessoryProvider {
    private final class Publication {
        let model: ChatAccessoryModel?
        let tap: (() -> Void)?
        let dismiss: (() -> Void)?
        let menu: (() -> ContextMenu?)?
        let editLoading: EditStateLoading?
        var ready: Bool
        var measuredWidth: CGFloat?

        init(model: ChatAccessoryModel?, tap: (() -> Void)?, dismiss: (() -> Void)?, menu: (() -> ContextMenu?)?, editLoading: EditStateLoading?) {
            self.model = model
            self.tap = tap
            self.dismiss = dismiss
            self.menu = menu
            self.editLoading = editLoading
            ready = model == nil
        }

        func bind(_ actions: ChatInputAccessoryLoomHost.Actions) {
            actions.tap = tap
            actions.dismiss = dismiss
            actions.menu = menu
        }
    }

    private weak var chatInteraction: ChatInteraction?
    private let role: String
    let nodeReady = Promise<Bool>()
    let host: ChatInputAccessoryLoomHost
    private var panelStack = ChatInputAccessoryPanelStack<ChatInputAccessoryPanelKey>()
    private var publication: Publication?
    private var fading: ChatAccessoryModel?
    private var fadingGeneration = 0
    private var chatTheme: TelegramPresentationTheme?
    private var lastMeasurementWidth: CGFloat?
    private var layoutSize: NSSize = .zero
    private struct PublishedLayout: Equatable {
        let size: NSSize
        let scale: CGFloat
        let palette: Int?
        let language: ObjectIdentifier
    }
    private var publishedLayout: PublishedLayout?
    private weak var publishedLayoutPublication: Publication?
    private(set) var size: NSSize = .zero

    let dismissals: ChatInputAccessoryDismissals

    var screen: ChatInputPartScreen { host.screen }
    var view: NSView { host.view }

    private var theme: TelegramPresentationTheme {
        chatInputResolvedTheme(chatTheme)
    }

    init?(chatInteraction: ChatInteraction, role: String = "accessory") {
        guard let host = ChatInputAccessoryLoomHost(context: chatInteraction.context, size: .zero, dismiss: nil, hasTap: false, model: nil, label: L.voiceOver.discardPreparedContent, progress: nil, scale: System.backingScale) else { return nil }
        host.relaxedEligibility = true
        host.view.wantsLayer = true
        host.screen.role = role
        self.host = host
        self.role = role
        self.chatInteraction = chatInteraction
        self.dismissals = ChatInputAccessoryDismissals.make(chatInteraction)
    }

    func attach(to document: ChatInputDocumentHost) {
        guard !screen.isAttached else { return }
        screen.view.removeFromSuperview()
        screen.attach(to: document, role: role)
        publish()
    }

    func detach(animated: Bool) {
        publishedLayout = nil
        publishedLayoutPublication = nil
        screen.detach(fade: animated ? 0.2 : 0)
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        publish()
    }

    func update(with state: ChatPresentationInterfaceState, context: any AccountContextProtocol, animated: Bool) {
        guard let chatInteraction else { return }
        let key = panelStack.update(availableKeys: ChatInputAccessoryResolver.keys(state))
        let resolution = ChatInputAccessoryResolver.resolve(key: key, state: state, context: context, chatInteraction: chatInteraction, dismissals: dismissals, presentation: { state })
        resolution.model?.backgroundColor = .clear
        let guarded = ChatInputAccessoryResolver.guarded(key: key, state: state, menu: resolution.menu, dismiss: resolution.dismiss, current: { [weak chatInteraction] in chatInteraction?.presentation })
        let publication = Publication(model: resolution.model, tap: resolution.tap, dismiss: guarded.dismiss, menu: guarded.menu, editLoading: resolution.editLoading)
        self.publication = publication
        if let model = publication.model {
            if let width = lastMeasurementWidth {
                model.measureSize(width - 10 - (model.cutout?.topLeft?.width ?? 0))
                size = NSMakeSize(width, model.size.height)
            }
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
        return ChatInputAccessoryResolver.isVisible(chatInteraction.presentation)
    }

    func measureSize(_ width: CGFloat) {
        lastMeasurementWidth = width
        guard let publication, let model = publication.model, publication.measuredWidth != width else { return }
        model.measureSize(width - 10 - (model.cutout?.topLeft?.width ?? 0))
        size = NSMakeSize(width, model.size.height)
        if publication.ready {
            publication.measuredWidth = width
        }
    }

    func updateLayout(_ size: NSSize, transition: ContainedViewLayoutTransition) {
        layoutSize = size
        if screen.isAttached {
            guard publishedLayout != currentLayout || publishedLayoutPublication !== publication else { return }
            publish()
            return
        }
        let visible = isVisibility()
        if visible, view.layer?.opacity == 0 {
            host.screen.updateNow()
        }
        publish()
        transition.updateAlpha(view: view, alpha: visible ? 1 : 0)
    }

    private var currentLayout: PublishedLayout {
        PublishedLayout(size: layoutSize, scale: host.backingScale, palette: screen.menuView?.theme.identity,
                        language: ObjectIdentifier(appCurrentLanguage))
    }

    private func publish() {
        guard let publication, screen.presenter != nil else { return }
        if publication.model != nil {
            guard publication.ready, publication.measuredWidth != nil, layoutSize.height > 0 else { return }
        }
        if let model = publication.model {
            fading = model
        } else if fading != nil {
            fadingGeneration += 1
            let generation = fadingGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.fadingGeneration == generation, self.publication?.model == nil else { return }
                self.fading = nil
                self.publish()
            }
        }
        let model = publication.model ?? fading
        let theme = self.theme
        let progress = publication.editLoading.map { ChatInputAccessoryLoomProgress(state: $0, text: theme.colors.text, accent: theme.colors.accent) }
        let host = self.host
        if screen.isAttached {
            publishedLayout = currentLayout
            publishedLayoutPublication = publication
        }
        host.update(size: layoutSize, dismiss: model == nil ? nil : theme.icons.chat_header_dismiss, hasTap: publication.tap != nil, model: model, label: L.voiceOver.discardPreparedContent, progress: progress, appearance: appAppearance, publishActions: { publication.bind(host.actions) })
    }
}
