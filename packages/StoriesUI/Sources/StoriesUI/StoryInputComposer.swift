import Cocoa
import TGUIKit
import TGModernGrowingTextView
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import InputView
import TelegramMedia
import TelegramMediaResources
import FoundationUtils
import ChatUI
import InAppSettings
import InputTextView
import LocalAnimations
import Localization
import SceneEffects
import ShortPeerRow
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import LoomCore
import LoomUI

final class StoryInputComposer {
    unowned let bar: StoryInputBar
    let isLive: Bool
    let field = StoryInputField()
    let contextContainer = View()
    let contextRelative = View()
    private let richTextImportDisposable = ChatDocumentPasteCoordinator()
    private let rtfAttachmentsDisposable = MetaDisposable()
    private let stealthDisposable = MetaDisposable()
    private let effectDisposable = MetaDisposable()
    private var recordingView: StoryRecordingView?
    private var effectView: LottiePlayerView?
    private(set) var inputState: StoryInputState = .none {
        didSet {
            if oldValue != inputState {
                inputStateDidUpdate?(inputState)
            }
        }
    }
    private var inputStateDidUpdate: ((StoryInputState) -> Void)?
    private var inputContextSize: NSSize?
    private var action: StoryInputActionSpec
    private var extra: StoryInputActionSpec?
    private var dynamicNames: [String: String] = [:]
    private var dynamicCounter = 0
    private(set) var sendAsView: ChatInputSendAsView?
    private(set) var sendAsHolder: StoryInputNativeHolder?
    private var barSize: CGSize = .zero
    private var lastGeometry: StoryInputGeometry.Reply?
    private var lastLive: StoryInputGeometry.Live?

    init(bar: StoryInputBar, isLive: Bool) {
        self.bar = bar
        self.isLive = isLive
        self.action = StoryInputActionSpec(state: .empty(isVoice: true), width: 46, height: isLive ? 40 : 50, dynamic: nil, paidPrice: "", paidStar: nil, paidTextWidth: 0)
        field.textInteractions.processEnter = { [weak self] event in
            return self?.enterPressed(event) ?? true
        }
        field.textInteractions.processPaste = { [weak self] pasteboard in
            return self?.processPaste(pasteboard) ?? false
        }
        field.textInteractions.processAttriburedCopy = { attributedString in
            return LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        }
        field.textView.interactions.inputDidUpdate = { [weak self] state in
            self?.inputDidUpdate(state)
        }
        field.textView.interactions.responderDidUpdate = { [weak self] in
            self?.responderDidUpdate()
        }
        bar.addSubview(contextContainer)
        contextContainer.addSubview(contextRelative)
        contextContainer.isHidden = isLive
    }

    deinit {
        richTextImportDisposable.dispose()
        rtfAttachmentsDisposable.dispose()
        stealthDisposable.dispose()
        effectDisposable.dispose()
    }

    private var arguments: StoryArguments? {
        bar.arguments
    }

    private var story: StoryContentItem? {
        bar.story
    }

    var isFirstResponder: Bool {
        bar.window?.firstResponder == field.textView.inputView
    }

    func install(_ f: ((StoryInputState) -> Void)?) {
        inputStateDidUpdate = f
    }

    func resetInputView() {
        bar.window?.makeFirstResponder(nil)
    }

    func clickedBackground() {
        if isLive, field.textView.inputView.isEditable != true {
            return
        }
        bar.window?.makeFirstResponder(field.textView.inputView)
    }

    func updateInputText(_ state: ChatTextInputState, prevState: ChatTextInputState) {
        field.textView.set(state)
        if prevState.inputText.isEmpty {
            field.textView.scrollToCursor()
        }
    }

    func setArguments(_ arguments: StoryArguments?, groupId: PeerId?) {
        bar.applyStoryInput(arguments, groupId: groupId, textView: field.textView)
    }

    func updateInputContext(with result: ChatPresentationInputQueryResult?, context: InputContextHelper, animated: Bool) {
        guard !isLive else {
            return
        }
        context.updatedSize = { [weak self] size, animated in
            self?.inputContextSize = size
            self?.updateInputState(animated: animated)
        }
        context.getHeight = {
            return 150
        }
        context.onDisappear = { [weak self] in
            self?.inputContextSize = nil
            self?.updateInputState(animated: animated)
        }
        context.context(with: result, for: contextContainer, relativeView: contextRelative, position: .above, animated: animated)
    }

    private func enterPressed(_ event: NSEvent) -> Bool {
        if FastSettings.checkSendingAbility(for: event) {
            let text = field.textView.string().trimmed
            if !text.isEmpty, let story, let peerId = story.peerId {
                arguments?.sendMessage(peerId, story.storyItem.id)
            }
            return true
        }
        return false
    }

    private func processPaste(_ pasteboard: NSPasteboard) -> Bool {
        guard let window = (bar.window as? Window), let arguments else {
            return false
        }
        let chatInteraction = arguments.chatInteraction
        let result = InputPasteboardParser.proccess(pasteboard: pasteboard, chatInteraction: chatInteraction, window: window)
        if result {
            if let data = pasteboard.data(forType: .kInApp) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: chatInteraction.interactionContext.isPremium)
                    chatInteraction.appendText(state.attributedString())
                    return true
                }
            }
            if let imported = InputPasteboardParser.attributedText(pasteboard) {
                let live = isLive
                richTextImportDisposable.paste(imported, interaction: chatInteraction) { [weak self, weak chatInteraction] attributed, insert in
                    guard let self, let chatInteraction else { return }
                    let (attributed, attachments) = attributed.applyRtf()
                    if live {
                        insert(attributed)
                        return
                    }
                    let attachmentAction = chatInteraction.captureDeferredSendAction()
                    if !attachments.isEmpty {
                        self.rtfAttachmentsDisposable.set((prepareTextAttachments(attachments) |> deliverOnMainQueue).start(next: { [weak chatInteraction] urls in
                            if !urls.isEmpty, attachmentAction.takeIfCurrent() {
                                chatInteraction?.showPreviewSender(urls, true, attributed)
                            }
                        }))
                    } else {
                        insert(attributed)
                    }
                }
                return true
            }
        }
        return !result
    }

    private func inputDidUpdate(_ state: Updated_ChatTextInputState) {
        guard let arguments else {
            return
        }
        if isLive {
            guard let window = (bar.window as? Window) else {
                return
            }
            let limit = arguments.interaction.presentation.max_input
            let maxEmoji = arguments.interaction.presentation.max_emoji
            let emojies = state.string.emojis
            if state.string.length <= limit && emojies.count <= maxEmoji {
                arguments.chatInteraction.update({
                    $0.withUpdatedEffectiveInputState(state.textInputState())
                })
            } else {
                field.textView.set(arguments.interaction.presentation.input)
                if emojies.count > maxEmoji {
                    showModalText(for: window, text: L.story.liveStreamInputEmojiLimitReached)
                } else {
                    showModalText(for: window, text: L.story.liveStreamInputLimitReached)
                }
                field.textView.shake(beep: true)
            }
        } else {
            arguments.chatInteraction.update({
                $0.withUpdatedEffectiveInputState(state.textInputState())
            })
        }
        let size = NSMakeSize(bar.frame.width, isLive ? liveFieldMetrics(barWidth: bar.frame.width).size.height : replyFieldMetrics(width: bar.frame.width - 150).size.height)
        place(size: size, animated: true)
    }

    private func responderDidUpdate() {
        inputState = isFirstResponder ? .focus : .none
        updateInputState(animated: true)
        DispatchQueue.main.async { [weak self] in
            self?.field.textView.setToEnd()
        }
    }

    func replyFieldMetrics(width: CGFloat) -> (size: CGSize, textHeight: CGFloat) {
        return StoryInputGeometry.replyField(measuredHeight: field.measuredHeight(width: width), width: width, singleLine: field.isSingleLine, minHeight: field.textView.min_height, maxHeight: field.textView.max_height)
    }

    private var toggleVisible: Bool {
        guard let state = arguments?.interaction.presentation else {
            return false
        }
        return !(state.inputInFocus || state.mediaCall?.messages?.messages.isEmpty == true)
    }

    private var likeVisible: Bool {
        guard let state = arguments?.interaction.presentation else {
            return false
        }
        return !state.input.inputText.isEmpty
    }

    func liveFieldMetrics(barWidth: CGFloat) -> (size: CGSize, textHeight: CGFloat) {
        let width = StoryInputGeometry.liveFieldWidth(bar: barWidth, toggleVisible: toggleVisible, likeWidth: likeVisible ? extra?.width : nil, actionWidth: action.width, sendAsWidth: sendAsView?.frame.width)
        return StoryInputGeometry.liveField(measuredHeight: field.measuredHeight(width: width), width: width, singleLine: field.isSingleLine, minHeight: field.textView.min_height, maxHeight: field.textView.max_height)
    }

    func updateInputState(animated: Bool) {
        guard let window = bar.window, let arguments, let content = window.contentView else {
            return
        }
        let presentation = arguments.interaction.presentation
        let windowWidth = content.frame.width
        let reservedWidth: CGFloat = isLive ? 150 : 100
        let supersize = StoryLayoutView.size.aspectFitted(NSMakeSize(windowWidth - reservedWidth, content.frame.height - 110))
        let editable = !presentation.inTransition
        let addition: CGFloat
        let wide: Bool
        if isLive {
            wide = presentation.wideInput && presentation.mediaCall?.inputEnabled == true
            addition = wide ? 60 : 0
            configure(wide: wide, editable: editable && presentation.mediaCall?.inputEnabled == true)
        } else {
            wide = presentation.inputRecording != nil || presentation.wideInput
            addition = wide ? 60 : 0
            configure(wide: wide, editable: editable)
        }
        let width = min(supersize.width + addition, windowWidth - 20)
        let size: NSSize
        if isLive {
            refreshAction(arguments: arguments, animated: animated)
            size = NSMakeSize(width, liveFieldMetrics(barWidth: width).size.height)
        } else {
            size = NSMakeSize(width, addition == 0 ? 50 : replyFieldMetrics(width: width - 150).size.height)
            refreshAction(arguments: arguments, animated: animated)
        }
        place(size: size, animated: animated)
    }

    private func configure(wide: Bool, editable: Bool) {
        let container = field.textView.inputView.textContainer
        if wide {
            container?.maximumNumberOfLines = 0
            container?.lineBreakMode = .byWordWrapping
            field.textView.inputView.isSelectable = true
        } else {
            container?.maximumNumberOfLines = 1
            container?.lineBreakMode = .byTruncatingTail
            field.textView.inputView.isSelectable = false
        }
        field.textView.inputView.isEditable = editable
    }

    func place(size: NSSize, animated: Bool) {
        guard let window = bar.window, let content = window.contentView else {
            return
        }
        let reservedWidth: CGFloat = isLive ? 150 : 100
        let aspect = StoryLayoutView.size.aspectFitted(NSMakeSize(content.frame.width - reservedWidth, content.frame.height - 110))
        var size = size
        if !isLive, inputState == .focus, let inputContextSize {
            size.height += inputContextSize.height
        }
        bar.frame = StoryInputGeometry.hostFrame(bottom: aspect.height + 60, width: size.width)
        barSize = size
        layoutContent(animated: animated)
    }

    private func layoutContent(animated: Bool) {
        guard let arguments, barSize.width > 0 else {
            return
        }
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        let presentation = arguments.interaction.presentation
        let top = StoryInputGeometry.top(barHeight: barSize.height)
        bar.activeRect = CGRect(x: 0, y: top, width: barSize.width, height: barSize.height)
        recordingView?.frame = bar.activeRect ?? .zero
        if isLive {
            let fieldSize = liveFieldMetrics(barWidth: barSize.width)
            field.textHeight = fieldSize.textHeight
            let sendAs = sendAsView.map { CGSize(width: $0.frame.width, height: $0.frame.height) }
            let geometry = StoryInputGeometry.live(bar: barSize, fieldSize: fieldSize.size, toggleVisible: toggleVisible, likeWidth: likeVisible ? extra?.width : nil, actionWidth: action.width, sendAs: sendAs).shifted(by: top)
            lastLive = geometry
            bar.publishLive(value: liveValue(geometry: geometry, presentation: presentation))
        } else {
            let fieldSize = replyFieldMetrics(width: barSize.width - 150)
            field.textHeight = fieldSize.textHeight
            let textRect = CGRect(x: 50, y: top + barSize.height - fieldSize.size.height, width: fieldSize.size.width, height: fieldSize.size.height)
            let geometry = StoryInputGeometry.reply(bar: barSize, actionWidth: action.width, fieldHeight: fieldSize.size.height).shifted(by: top)
            lastGeometry = geometry
            if let inputContextSize {
                transition.updateFrame(view: contextContainer, frame: CGRect(origin: CGPoint(x: 0, y: textRect.minY - inputContextSize.height), size: NSMakeSize(barSize.width, inputContextSize.height)))
            } else {
                transition.updateFrame(view: contextContainer, frame: CGRect(origin: CGPoint(x: 0, y: textRect.minY - 1), size: NSMakeSize(barSize.width, 1)))
            }
            transition.updateFrame(view: contextRelative, frame: CGRect(origin: CGPoint(x: 0, y: contextContainer.frame.height), size: NSMakeSize(barSize.width, 1)))
            bar.publishReply(value: replyValue(geometry: geometry, presentation: presentation))
        }
    }

    func anchorRect(_ id: String) -> CGRect? {
        switch id {
        case "reply.action":
            return lastGeometry?.action
        case "live.action":
            return lastLive?.action
        case "reply.attach":
            return lastGeometry?.attach
        case "live.like":
            return lastLive?.like
        default:
            return nil
        }
    }

    private func actionValue(spec: StoryInputActionSpec, rect: CGRect, glass: Bool) -> [String: Value] {
        let state = spec.state
        var paid: Value = .record(["on": .bool(false), "w": .double(0), "price": .string(""), "bg": .string(""), "fg": .string(""), "star": StoryInputValues.emptyImage])
        var dynamic = StoryInputValues.emptyImage
        var icon = StoryInputValues.emptyImage
        var press = StoryInputValues.emptyImage
        if case .paid = state, let star = spec.paidStar {
            paid = .record([
                "on": .bool(true),
                "w": .double(Double(spec.width)),
                "price": .string(spec.paidPrice),
                "bg": .string(theme.colors.accent.storyInputHex),
                "fg": .string(theme.colors.underSelectedColor.storyInputHex),
                "star": StoryInputValues.image(name: dynamicName("paidStar.\(theme.colors.underSelectedColor.storyInputHex)", image: star), size: star.backingSize),
            ])
        } else if let dynamicImage = spec.dynamic {
            dynamic = StoryInputValues.image(name: dynamicName(state.key, image: dynamicImage), size: dynamicImage.backingSize)
        } else if let icons = state.icon {
            icon = StoryInputValues.icon(icons.normal, size: bar.store.install(icons.normal))
            press = StoryInputValues.icon(icons.pressed, size: bar.store.install(icons.pressed))
        }
        var tooltip = ""
        if state == .share, story?.storyItem.isForwardingDisabled == true, story?.canCopyLink == false {
            tooltip = L.story.inputCantShare
        }
        var value = StoryInputValues.rectFields(rect)
        value["key"] = .string(state.key)
        value["glass"] = .bool(glass)
        value["tint"] = .string(darkAppearance.colors.accent.storyInputHex)
        value["label"] = .string(label(for: state))
        value["tooltip"] = .string(tooltip)
        value["icon"] = icon
        value["press"] = press
        value["dyn"] = dynamic
        value["paid"] = paid
        return value
    }

    private func label(for state: StoryInputActionState) -> String {
        switch state {
        case .text, .paid:
            return L.voiceOver.messageContextSend
        case let .empty(isVoice):
            return isVoice ? L.voiceOver.chatRecordModeVoiceMessage : L.voiceOver.chatRecordModeVideoMessage
        case .share:
            return L.voiceOver.commonShare
        case .setPrice:
            return L.voiceOver.commonSetPrice
        case .emoji:
            return L.voiceOver.commonEmoji
        case .starPrice, .starReactions:
            return L.voiceOver.commonStars
        }
    }

    private func forgetDynamic(for key: String) {
        if let name = dynamicNames.removeValue(forKey: key) {
            bar.store.remove(name: name)
        }
    }

    private func dynamicName(_ key: String, image: CGImage) -> String {
        if let name = dynamicNames[key] {
            return name
        }
        dynamicCounter += 1
        let name = StoryInputLoomLibrary.imagePrefix + "dyn:\(bar.token):\(dynamicCounter)"
        dynamicNames[key] = name
        bar.store.set(image, name: name)
        return name
    }

    private func replyValue(geometry: StoryInputGeometry.Reply, presentation: StoryInteraction.State) -> Value {
        let hasReaction = bar.likeView?.hasReaction ?? false
        let glyph: StoryInputLikeGlyph = presentation.wideInput ? (presentation.emojiState == .emoji ? .emoji : .stickers) : .like
        let likeIcon = glyph.icon
        let likePressed = glyph.pressedIcon
        let like: Value = .record([
            "x": .double(Double(geometry.like.minX)),
            "y": .double(Double(geometry.like.minY)),
            "hasReaction": .bool(hasReaction),
            "icon": StoryInputValues.icon(likeIcon, size: bar.store.install(likeIcon)),
            "press": StoryInputValues.icon(likePressed, size: bar.store.install(likePressed)),
        ])
        let attach: Value = .record([
            "x": .double(Double(geometry.attach.minX)),
            "y": .double(Double(geometry.attach.minY)),
            "icon": StoryInputValues.icon(.attach, size: bar.store.install(.attach)),
            "press": StoryInputValues.icon(.attachPressed, size: bar.store.install(.attachPressed)),
        ])
        let glass: Bool
        if case .text = action.state {
            glass = System.liquidGlass
        } else {
            glass = false
        }
        return .record([
            "w": .double(Double(barSize.width)),
            "h": .double(Double(StoryInputGeometry.hostHeight)),
            "barH": .double(Double(barSize.height)),
            "top": .double(Double(StoryInputGeometry.top(barHeight: barSize.height))),
            "bg": .string(NSColor.blackTransparent.storyInputHex),
            "attach": attach,
            "field": StoryInputValues.rect(geometry.field),
            "like": like,
            "action": .record(actionValue(spec: action, rect: geometry.action, glass: glass)),
        ])
    }

    private func liveValue(geometry: StoryInputGeometry.Live, presentation: StoryInteraction.State) -> Value {
        let toggleOn = toggleVisible
        var toggleIcon = StoryInputIcon.toggleConceal
        var unread = false
        if let lastHide = presentation.lastHideMessageId {
            unread = presentation.mediaCall?.messages?.messages.contains(where: { $0.id.id > lastHide }) ?? false
            toggleIcon = unread ? .toggleRevealUnread : .toggleReveal
        }
        let toggle: Value = .record([
            "on": .bool(toggleOn),
            "x": .double(Double(geometry.toggle.minX)),
            "y": .double(Double(geometry.toggle.minY)),
            "bg": .string(darkAppearance.colors.grayBackground.withAlphaComponent(0.8).storyInputHex),
            "label": .string(presentation.lastHideMessageId != nil ? L.voiceOver.commonShow : L.voiceOver.commonHide),
            "value": .string(unread ? L.voiceOver.commonUnread : ""),
            "icon": StoryInputValues.icon(toggleIcon, size: bar.store.install(toggleIcon)),
        ])
        var sendAs: Value = .record(["on": .bool(false), "x": .double(0), "y": .double(0), "w": .double(0), "h": .double(0)])
        if let rect = geometry.sendAs {
            var fields = StoryInputValues.rectFields(rect)
            fields["on"] = .bool(true)
            sendAs = .record(fields)
        }
        var like: Value = .record(["on": .bool(false)])
        if let rect = geometry.like, let extra {
            var fields = actionValue(spec: extra, rect: rect, glass: false)
            fields["on"] = .bool(true)
            like = .record(fields)
        }
        let glass: Bool
        if case .text = action.state {
            glass = System.liquidGlass
        } else {
            glass = false
        }
        return .record([
            "w": .double(Double(barSize.width)),
            "h": .double(Double(StoryInputGeometry.hostHeight)),
            "bg": .string(darkAppearance.colors.grayBackground.withAlphaComponent(0.8).storyInputHex),
            "toggle": toggle,
            "container": StoryInputValues.rect(geometry.container),
            "sendAs": sendAs,
            "field": StoryInputValues.rect(geometry.field),
            "like": like,
            "action": .record(actionValue(spec: action, rect: geometry.action, glass: glass)),
        ])
    }

    private func spec(for state: StoryInputActionState, height: CGFloat, arguments: StoryArguments) -> StoryInputActionSpec {
        var width: CGFloat = 46
        var dynamic: CGImage?
        var paidPrice = ""
        var paidStar: CGImage?
        var paidTextWidth: CGFloat = 0
        switch state {
        case let .starPrice(value):
            let image = StoryInputBadges.starPrice(value)
            dynamic = image
            width = image.backingSize.width
        case let .starReactions(value, pending, _):
            let image = StoryInputBadges.starReactions(value: value, hasPending: pending)
            dynamic = image
            width = image.backingSize.width
        case let .paid(price):
            let star = theme.icons.chat_input_star
            paidStar = star
            paidPrice = price.prettyNumber
            paidTextWidth = StoryInputBadges.paidTextWidth(price)
            width = StoryInputGeometry.paidWidth(starWidth: star.backingSize.width, textWidth: paidTextWidth)
        default:
            break
        }
        return StoryInputActionSpec(state: state, width: width, height: height, dynamic: dynamic, paidPrice: paidPrice, paidStar: paidStar, paidTextWidth: paidTextWidth)
    }

    private func resolveActionState(_ presentation: StoryInteraction.State, arguments: StoryArguments) -> StoryInputActionState {
        if isLive {
            if let stars = presentation.messageStarPrice, !presentation.input.inputText.isEmpty {
                return .starPrice(stars)
            }
            let totalStars = presentation.mediaCall?.messages?.totalStars ?? 0
            let pending = presentation.mediaCall?.messages?.pendingMyStars ?? 0
            let myStars = presentation.mediaCall?.messages?.topStars.first(where: { $0.isMy })?.amount
            if field.textView.string().isEmpty {
                return .starReactions(totalStars + pending, pending > 0, myStars)
            }
            if let stars = arguments.chatInteraction.presentation.sendPaidMessageStars {
                return .paid(stars.value)
            }
            return .text
        }
        if !isFirstResponder && story?.sharable == true {
            return .share
        }
        if field.textView.string().isEmpty {
            return .empty(isVoice: presentation.recordType == .voice)
        }
        if let stars = arguments.chatInteraction.presentation.sendPaidMessageStars {
            return .paid(stars.value)
        }
        return .text
    }

    private func refreshAction(arguments: StoryArguments, animated: Bool) {
        let presentation = arguments.interaction.presentation
        let state = resolveActionState(presentation, arguments: arguments)
        let height: CGFloat = isLive ? 40 : 50
        if state != action.state || action.height != height {
            forgetDynamic(for: action.state.key)
            action = spec(for: state, height: height, arguments: arguments)
        }
        if isLive {
            let likeState: StoryInputActionState = presentation.messageStarPrice != nil ? .emoji : .setPrice
            if extra?.state != likeState {
                if let previous = extra {
                    forgetDynamic(for: previous.state.key)
                }
                extra = spec(for: likeState, height: 40, arguments: arguments)
            }
        }
    }

    func updateState(_ state: StoryInteraction.State, animated: Bool) {
        guard let arguments else {
            return
        }
        if !isLive, let story, let likeView = bar.likeView {
            likeView.update(story, state: state, context: arguments.context, animated: animated)
        }
        updateInputState(animated: animated)
        updateRecordingState(state, animated: animated)
        if isLive {
            updateSendAs(state, arguments: arguments, animated: animated)
        }
        updatePlaceholder()
    }

    func updateStory(animated: Bool) {
        guard let arguments, let story else {
            return
        }
        if !isLive, let likeView = bar.likeView {
            likeView.update(story, state: arguments.interaction.presentation, context: arguments.context, animated: animated)
        }
        layoutContent(animated: animated)
    }

    func refreshLayout(animated: Bool) {
        layoutContent(animated: animated)
    }

    private func updateRecordingState(_ state: StoryInteraction.State, animated: Bool) {
        updateStoryRecordingView(state, arguments: arguments, animated: animated, in: bar, recordingView: &recordingView)
        recordingView?.frame = bar.activeRect ?? bar.bounds
    }

    private func updateSendAs(_ state: StoryInteraction.State, arguments: StoryArguments, animated: Bool) {
        if var sendAs = state.mediaCall?.state?.sendAs, !sendAs.isEmpty, let myPeer = arguments.context.myPeer {
            sendAs.append(.init(peer: .init(myPeer), subscribers: nil, isPremiumRequired: false))
            let current: ChatInputSendAsView
            if let view = sendAsView {
                current = view
            } else {
                current = ChatInputSendAsView(frame: NSMakeRect(0, 0, 40, 40))
                sendAsView = current
                sendAsHolder = StoryInputNativeHolder(view: current)
            }
            let currentPeerId = state.mediaCall?.state?.defaultSendAs ?? arguments.context.peerId
            current.menuPresentation = .init(colors: darkAppearance.colors)
            current.update(sendAs, currentPeerId: currentPeerId, chatInteraction: arguments.chatInteraction, animated: animated, photoSize: 28)
        } else if sendAsView != nil {
            sendAsView = nil
            sendAsHolder = nil
        }
        layoutContent(animated: animated)
    }

    private func updatePlaceholder() {
        guard let arguments else {
            return
        }
        let presentation = arguments.interaction.presentation
        let text: String
        if isLive {
            let isEnabled = presentation.mediaCall?.state?.messagesEnabled?.isEnabled == true
            if !isEnabled {
                text = L.story.liveStreamInputCommentsDisabled
            } else if let slowmode = presentation.slowMode, let timeout = slowmode.timeout {
                text = L.story.slowModePlaceholder(smartTimeleftText(Int(timeout)))
            } else {
                text = L.messages.placeholderSentMessageSmall
            }
        } else if let slowmode = presentation.slowMode, let timeout = slowmode.timeout {
            text = L.story.slowModePlaceholder(smartTimeleftText(Int(timeout)))
        } else if let cooldown = presentation.stealthMode.activeUntilTimestamp {
            stealthDisposable.set(delaySignal(0.3).start(completed: { [weak self] in
                self?.updatePlaceholder()
            }))
            text = L.story.stealthModePlaceholder(smartTimeleftText(Int(cooldown - arguments.context.timestamp)))
        } else {
            stealthDisposable.set(nil)
            if presentation.entryId?.namespace == Namespaces.Peer.CloudChannel {
                text = L.story.inputGroupPlaceholder
            } else {
                text = L.story.inputPlaceholder
            }
        }
        field.textView.placeholder = text
    }

    private func attachMenu() -> ContextMenu {
        let menu = StoryViewerLoomMenus.make(presentation: .current(darkAppearance.colors), betterInside: true)
        menu.addItem(ContextMenuItem(L.story.inputAttach, handler: { [weak self] in
            self?.arguments?.attachPhotoOrVideo(nil)
        }, itemImage: MenuAnimation.menu_shared_media.value))
        menu.addItem(ContextMenuItem(L.story.inputFile, handler: { [weak self] in
            self?.arguments?.attachFile()
        }, itemImage: MenuAnimation.menu_file.value))
        return menu
    }

    private func copyLinkMenu() -> ContextMenu {
        let menu = StoryViewerLoomMenus.make()
        menu.addItem(ContextMenuItem(L.modal.copyLink, handler: { [weak self] in
            if let story = self?.story {
                self?.arguments?.copyLink(story)
            }
        }, itemImage: MenuAnimation.menu_copy_link.value))
        return menu
    }

    private func starPriceMenu() -> ContextMenu {
        let menu = StoryViewerLoomMenus.make(presentation: .current(darkPalette))
        if let story, let peerId = story.peerId {
            menu.addItem(ContextMenuItem(L.story.liveStreamInputSend, handler: { [weak self] in
                self?.arguments?.sendMessage(peerId, story.storyItem.id)
            }, itemImage: MenuAnimation.menu_send_now.value))
        }
        menu.addItem(ContextSeparatorItem())
        menu.addItem(ContextMenuItem(L.story.liveStreamInputEdit, handler: { [weak self] in
            self?.arguments?.setMessagePrice()
        }, itemImage: MenuAnimation.menu_change_colors.value))
        menu.addItem(ContextMenuItem(L.story.liveStreamInputReset, handler: { [weak self] in
            self?.arguments?.resetMessagePrice()
        }, itemMode: .destruct, itemImage: MenuAnimation.menu_reset.value))
        return menu
    }

    private func actionMenu(for state: StoryInputActionState) -> ContextMenu? {
        if case .starPrice = state {
            return starPriceMenu()
        }
        if state == .share, story?.storyItem.isForwardingDisabled == true, story?.canCopyLink != false {
            return copyLinkMenu()
        }
        return nil
    }

    func handle(_ name: String) {
        guard let arguments, let story else {
            return
        }
        switch name {
        case "focus":
            clickedBackground()
        case "attach":
            bar.show(attachMenu(), anchor: "reply.attach")
        case "like":
            if arguments.interaction.presentation.wideInput, let likeView = bar.likeView {
                arguments.showEmojiPanel(likeView)
            } else {
                bar.like(.init(item: .builtin("❤️".withoutColorizer), fromRect: nil), resetIfNeeded: true)
            }
        case "likePanel":
            if let likeView = bar.likeView {
                arguments.showLikePanel(likeView, story)
            }
        case "actionTap":
            actionTapped(arguments: arguments, story: story)
        case "actionMenu":
            switch action.state {
            case .starReactions:
                arguments.reactStars(false)
            default:
                if let menu = actionMenu(for: action.state) {
                    bar.show(menu, anchor: isLive ? "live.action" : "reply.action")
                }
            }
        case "actionLong":
            switch action.state {
            case .empty:
                arguments.startRecording(false)
            case .starReactions:
                arguments.reactStars(false)
            default:
                if let menu = actionMenu(for: action.state) {
                    bar.show(menu, anchor: isLive ? "live.action" : "reply.action")
                }
            }
        case "extraTap":
            switch extra?.state {
            case .setPrice:
                arguments.setMessagePrice()
            case .emoji:
                arguments.showEmojiPanel(bar.controlAnchor(id: "live.like"))
            default:
                break
            }
        case "toggle":
            arguments.toggleMessages(arguments.interaction.presentation.mediaCall?.messages?.messages.last?.id.id)
        default:
            break
        }
    }

    private func actionTapped(arguments: StoryArguments, story: StoryContentItem) {
        let id = isLive ? "live.action" : "reply.action"
        switch action.state {
        case .text, .paid:
            if let peerId = story.peerId {
                arguments.sendMessage(peerId, story.storyItem.id)
            }
        case .share:
            if story.storyItem.isForwardingDisabled {
                if let menu = actionMenu(for: .share) {
                    bar.show(menu, anchor: id)
                }
            } else {
                arguments.share(story)
            }
        case .starReactions:
            arguments.reactStars(true)
            playEffect()
        case .setPrice:
            arguments.setMessagePrice()
        case .emoji:
            arguments.showEmojiPanel(bar.controlAnchor(id: id))
        case .starPrice:
            bar.show(starPriceMenu(), anchor: id)
        case .empty:
            arguments.toggleRecordType()
        }
    }

    private func playEffect() {
        let rect = isLive ? lastLive?.action : lastGeometry?.action
        guard let rect else {
            return
        }
        let size: NSSize = NSMakeSize(rect.width + 10, rect.height + 10)
        let file = LocalAnimatedSticker.premium_reaction_effect_5.file
        if TelegramUtilsHooks.shared.isLite(.emoji_effects) {
            return
        }
        let fileSignal: Signal<MediaResourceData, NoError>
        if let resource = file.resource as? LocalBundleResource, let path = resource.path {
            fileSignal = .single(MediaResourceData(path: path, offset: 0, size: 0, complete: true))
        } else {
            fileSignal = .complete()
        }
        let signal: Signal<LottieAnimation?, NoError> = fileSignal
        |> filter { $0.complete }
        |> map { value -> Data? in
            return value.read()
        }
        |> filter {
            $0 != nil
        }
        |> map {
            $0!
        }
        |> take(1)
        |> map { data in
            return LottieAnimation(compressed: data, key: .init(key: .bundle("_live_stream_effect"), size: size), cachePurpose: .none, playPolicy: .once, metalSupport: false)
        } |> deliverOnMainQueue
        effectDisposable.set(signal.start(next: { [weak self] animation in
            if let animation {
                self?.runEffect(animation, in: rect)
            }
        }))
    }

    private func runEffect(_ animation: LottieAnimation, in rect: CGRect) {
        let player = LottiePlayerView(frame: CGRect(origin: CGPoint(x: rect.midX - animation.size.width / 2, y: rect.midY - animation.size.height / 2), size: animation.size))
        player.set(animation, reset: true)
        effectView = player
        player.isEventLess = true
        player.userInteractionEnabled = false
        bar.addSubview(player)
        animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak self, weak player] in
            if let player {
                performSubviewRemoval(player, animated: false)
                if self?.effectView == player {
                    self?.effectView = nil
                }
            }
        }, {})
    }
}
