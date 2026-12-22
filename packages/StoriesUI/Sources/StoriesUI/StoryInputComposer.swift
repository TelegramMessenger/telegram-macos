import Foundation; import PlatformServices
import LoomAppKit; import Colors
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import InputView
import LottiePlayer
import TelegramMediaResources
import FoundationUtils
import InAppSettings
import InputTextView
import TelegramContext
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI

extension PlatformColor {
    var storyInputHex: String {
        loomSRGBHex(uppercase: false)
    }
}

final class StoryInputComposer {
    unowned let bar: StoryInputBar
    let isLive: Bool
    let field = StoryInputField()
    let contextContainer = View()
    let contextRelative = View()
    private let richTextImportDisposable: any StoryDocumentPasteCoordinator = StoriesHooks.shared.makeStoryDocumentPasteCoordinator()
    private let rtfAttachmentsDisposable = MetaDisposable()
    private let effectDisposable = MetaDisposable()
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
    private var sendAsHost: StorySendAs?
    private(set) var sendAsHolder: StoryHostedView<LoomView>?

    init(bar: StoryInputBar, isLive: Bool) {
        self.bar = bar
        self.isLive = isLive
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
        bar.view.addSubview(contextContainer)
        contextContainer.addSubview(contextRelative)
        contextContainer.isHidden = isLive
    }

    deinit {
        richTextImportDisposable.dispose()
        rtfAttachmentsDisposable.dispose()
        effectDisposable.dispose()
    }

    private var arguments: StoryArguments? {
        bar.arguments
    }

    private var story: StoryContentItem? {
        bar.story
    }

    var isFirstResponder: Bool {
        bar.view.window?.firstResponder == field.textView.responder
    }

    func install(_ f: ((StoryInputState) -> Void)?) {
        inputStateDidUpdate = f
    }

    func resetInputView() {
        bar.view.window?.makeFirstResponder(nil)
    }

    func clickedBackground() {
        if isLive, field.textView.isEditable != true {
            return
        }
        bar.view.window?.makeFirstResponder(field.textView.responder)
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

    func updateInputContext(chatSession: any StoryChatSession, animated: Bool) {
        guard !isLive else {
            return
        }
        chatSession.updateInputContext(in: contextContainer, relativeView: contextRelative, animated: animated, updatedSize: { [weak self] size, animated in
            self?.inputContextSize = size
            self?.updateInputState(animated: animated)
        }, onDisappear: { [weak self] in
            self?.inputContextSize = nil
            self?.updateInputState(animated: animated)
        })
    }

    private func enterPressed(_ event: PlatformInputEvent) -> Bool {
        if FastSettings.checkSendingAbility(for: event) {
            let text = field.textView.string().trimmed
            if !text.isEmpty, let story, let peerId = story.peerId {
                arguments?.actions?.sendMessage(peerId, story.storyItem.id)
            }
            return true
        }
        return false
    }

    private func processPaste(_ pasteboard: PlatformPasteboard) -> Bool {
        guard let window = (bar.view.window as? Window), let arguments else {
            return false
        }
        let chatSession = arguments.chatSession
        let result = chatSession.processPasteboard(pasteboard, window: window)
        if result {
            if let data = pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: chatSession.interactionContext.isPremium)
                    chatSession.appendText(state.textInputState())
                    return true
                }
            }
            if let imported = StoriesHooks.shared.pasteboardRichText(pasteboard) {
                let live = isLive
                richTextImportDisposable.paste(imported, chatSession: chatSession) { [weak self, weak chatSession] paste, insert in
                    guard let self, let chatSession else { return }
                    let attachments = paste.attachments.compactMap(\.fileWrapper)
                    if live {
                        insert(paste.state)
                        return
                    }
                    let attachmentAction = chatSession.captureDeferredSendAction()
                    if !attachments.isEmpty {
                        self.rtfAttachmentsDisposable.set((prepareTextAttachments(attachments) |> deliverOnMainQueue).start(next: { [weak chatSession] urls in
                            if !urls.isEmpty, attachmentAction.takeIfCurrent() {
                                chatSession?.showPreviewSender(urls, asMedia: true, caption: paste.state, analyticsContext: nil, journey: nil)
                            }
                        }))
                    } else {
                        insert(paste.state)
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
            guard bar.view.window is Window else {
                return
            }
            let (limit, maxEmoji) = arguments.interaction.presentation.inputLimits
            let emojies = state.string.emojis
            if state.string.length <= limit && emojies.count <= maxEmoji {
                arguments.chatSession.updateEffectiveInputState(state.textInputState())
            } else {
                field.textView.set(arguments.interaction.presentation.input)
                arguments.actions?.notice(emojies.count > maxEmoji ? "liveEmojiLimit" : "liveInputLimit")
                field.textView.scrollView.shake(beep: true)
            }
        } else {
            arguments.chatSession.updateEffectiveInputState(state.textInputState())
        }
        updateInputState(animated: true)
    }

    private func responderDidUpdate() {
        inputState = isFirstResponder ? .focus : .none
        updateInputState(animated: true)
        DispatchQueue.main.async { [weak self] in
            self?.field.textView.setToEnd()
        }
    }

    func updateInputState(animated: Bool) {
        guard let arguments, let size = bar.view.window?.contentView?.frame.size else { return }
        let state = arguments.interaction.presentation
        let messages = state.mediaCall?.messages
        let sendAs = sendAsHost?.view.frame.size
        let storySize = StoryLayoutView.size
        let facts: Value = .record([
            "live": .bool(isLive), "windowWidth": .double(size.width), "windowHeight": .double(size.height),
            "storyWidth": .double(storySize.width), "storyHeight": .double(storySize.height),
            "wide": .bool(state.wideInput), "recording": .bool(state.inputRecording != nil),
            "transition": .bool(state.inTransition), "enabled": .bool(state.mediaCall?.inputEnabled == true),
            "focused": .bool(isFirstResponder), "inputInFocus": .bool(state.inputInFocus),
            "fieldEmpty": .bool(field.textView.string().isEmpty), "presentationEmpty": .bool(state.input.inputText.isEmpty),
            "voice": .bool(state.recordType == .voice), "sharable": .bool(story?.sharable == true),
            "forwardingDisabled": .bool(story?.storyItem.isForwardingDisabled == true), "canCopyLink": .bool(story?.canCopyLink == true),
            "price": arguments.chatSession.sendPaidMessageStars.map { .int(Int($0.value)) } ?? .null,
            "starPrice": state.messageStarPrice.map { .int(Int($0)) } ?? .null,
            "pendingStars": .int(Int(messages?.pendingMyStars ?? 0)), "totalStars": .int(Int(messages?.totalStars ?? 0)),
            "messagesEmpty": .bool(messages?.messages.isEmpty == true), "hidden": .bool(state.lastHideMessageId != nil),
            "unread": .bool(state.lastHideMessageId.map { last in messages?.messages.contains { $0.id.id > last } == true } ?? false),
            "sendAs": sendAs.map { .record(["on": true, "w": .double($0.width), "h": .double($0.height)]) } ?? .null,
            "like": .record(["hasReaction": .bool(bar.hasReaction), "reaction": bar.reactionValue,
                "reactionAnimated": .bool(bar.reactionAnimated), "wideInput": .bool(state.wideInput), "emojiState": .int(Int(state.emojiState.rawValue))]),
            "background": .string(PlatformColor.blackTransparent.storyInputHex), "dot": .string(darkPalette.accent.storyInputHex),
            "glass": .bool(System.liquidGlass), "ink": .record([
                "idleBg": .string(darkAppearance.colors.grayBackground.withAlphaComponent(0.8).storyInputHex),
                "paidBg": .string(theme.colors.accent.storyInputHex), "paidFg": .string(theme.colors.underSelectedColor.storyInputHex),
                "tint": .string(darkAppearance.colors.accent.storyInputHex)])
        ])
        guard case let .record(plan)? = bar.composerPlan("prepareField", result: "composerField", [facts]),
              let width = plan["fieldWidth"]?.asDouble else { return }
        configure(wide: plan["wide"]?.isTruthy == true, editable: plan["editable"]?.isTruthy == true)
        let measurement: [Value] = [facts, .double(field.measuredHeight(width: width)), .bool(field.isSingleLine),
            .double(field.textView.min_height), .double(field.textView.max_height), inputContextSize.map { .double($0.height) } ?? .null]
        guard case let .record(layout)? = bar.composerPlan("finishField", result: "composerLayout", measurement),
              let host = StoryStagePlacement.rect(layout["host"]), let active = StoryStagePlacement.rect(layout["bar"]),
              let height = layout["textHeight"]?.asDouble, let value = layout["value"] else { return }
        bar.frame = host
        bar.activeRect = active
        field.textHeight = height
        if !isLive, let context = StoryStagePlacement.rect(layout["context"]), let relative = StoryStagePlacement.rect(layout["relative"]) {
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            transition.updateFrame(view: contextContainer, frame: context)
            transition.updateFrame(view: contextRelative, frame: relative)
        }
        bar.publish(value)
    }

    private func configure(wide: Bool, editable: Bool) {
        let editor = field.textView
        if wide {
            editor.maximumNumberOfLines = 0
            editor.lineBreakMode = .byWordWrapping
            editor.isSelectable = true
        } else {
            editor.maximumNumberOfLines = 1
            editor.lineBreakMode = .byTruncatingTail
            editor.isSelectable = false
        }
        editor.isEditable = editable
    }

    func updateState(_ state: StoryInteraction.State, animated: Bool) {
        guard let arguments else {
            return
        }
        if !isLive, let story {
            bar.updateReaction(story, state: state, animated: animated)
        }
        if isLive { updateSendAs(state, arguments: arguments, animated: animated) }
        updateInputState(animated: animated)
        bar.updateRecordingState(state, animated: animated)
        updatePlaceholder()
    }

    func updateStory(animated: Bool) {
        guard let arguments, let story else {
            return
        }
        if !isLive {
            bar.updateReaction(story, state: arguments.interaction.presentation, animated: animated)
        }
        updateInputState(animated: animated)
    }

    private func updateSendAs(_ state: StoryInteraction.State, arguments: StoryArguments, animated: Bool) {
        if var sendAs = state.mediaCall?.state?.sendAs, !sendAs.isEmpty, let myPeer = arguments.context.myPeer {
            sendAs.append(.init(peer: .init(myPeer), subscribers: nil, isPremiumRequired: false))
            if sendAsHost == nil {
                sendAsHost = StoriesHooks.shared.makeStorySendAsView(arguments.chatSession)
                sendAsHolder = sendAsHost.map { StoryHostedView(view: $0.view, followsAncestorMotion: true) }
            }
            let currentPeerId = state.mediaCall?.state?.defaultSendAs ?? arguments.context.peerId
            sendAsHost?.update(sendAs, currentPeerId, arguments.chatSession, animated, 28)
        } else if sendAsHost != nil {
            sendAsHost = nil
            sendAsHolder = nil
        }
    }

    private func updatePlaceholder() {
        guard let arguments else { return }
        let state = arguments.interaction.presentation
        let facts: Value = .record([
            "live": .bool(isLive), "closed": .bool(state.closed), "enabled": .bool(state.mediaCall?.state?.messagesEnabled?.isEnabled == true),
            "slow": state.slowMode?.timeout.map { .int(Int($0)) } ?? .null,
            "until": state.stealthMode.activeUntilTimestamp.map { .int(Int($0)) } ?? .null, "now": .int(Int(arguments.context.timestamp)),
            "channel": .bool(state.entryId?.namespace == Namespaces.Peer.CloudChannel)
        ])
        field.textView.placeholder = bar.composerPlan("refreshPlaceholder", result: "placeholder", [facts])?.asString ?? ""
    }

    func handle(_ name: String, _ values: [Value]) {
        guard let arguments, let story else { return }
        let anchor = values.first?.asString ?? (isLive ? "live.action" : "reply.action")
        switch name {
        case "refreshHint":
            updatePlaceholder()
        case "focus":
            clickedBackground()
        case "attach":
            bar.show(name, anchor: "reply.attach")
        case "attachMedia":
            arguments.actions?.attachPhotoOrVideo(nil)
        case "attachFile":
            arguments.actions?.attachFile()
        case "copyLink":
            arguments.actions?.copyLink(story)
        case "resetPrice":
            arguments.actions?.resetMessagePrice()
        case "replyEmoji":
            arguments.actions?.showEmojiPanel(bar.likeAnchor)
        case "send":
            if let peerId = story.peerId { arguments.actions?.sendMessage(peerId, story.storyItem.id) }
        case "shareStory":
            arguments.actions?.share(story)
        case "reactStars":
            let immediate = values.first?.isTruthy == true
            arguments.actions?.reactStars(immediate)
            if immediate { playEffect() }
        case "setPrice":
            arguments.actions?.setMessagePrice()
        case "emoji":
            arguments.actions?.showEmojiPanel(bar.controlAnchor(id: anchor))
        case "starPriceMenu", "copyLinkMenu":
            bar.show(name, anchor: anchor)
        case "toggleRecordType":
            arguments.actions?.toggleRecordType()
        case "startRecording":
            arguments.actions?.startRecording(false)
        case "toggle":
            arguments.actions?.toggleMessages(arguments.interaction.presentation.mediaCall?.messages?.messages.last?.id.id)
        default:
            break
        }
    }

    private func playEffect() {
        guard let rect = bar.inputFrame(id: isLive ? "live.action" : "reply.action") else {
            return
        }
        let size: NSSize = NSMakeSize(rect.width + 10, rect.height + 10)
        let file = storiesBundleStickerFile("premium_reaction_effect_5")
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
            return LottieAnimation(compressed: data, key: .init(key: .bundle("_live_stream_effect"), size: size), cachePurpose: .none, playPolicy: .once)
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
        bar.view.addSubview(player)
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
