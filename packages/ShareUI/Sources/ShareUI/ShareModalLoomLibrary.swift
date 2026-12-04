import Cocoa
import FoundationUtils
import TGUIKit
import SwiftSignalKit
import TelegramCore
import HiddenChats
import Localization
import Postbox
import InAppSettings
import InputView
import AlertsUI
import ChatHistoryModel
import ChatUI
import ChatListUI
import EntertainmentUI
import InputTextView
import LocalAnimations
import MessageUtils
import ShortPeerRow
import TelegramContext
import InlineStickers
import TelegramTheme
import TelegramUtils
import Strings
import TelegramMediaUtils
import ChatModeTypes
import InlineStickerLayer
import InputDataUI
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegram

struct ShareModalLoomConfig {
    let environment: LoomUIEnvironment
    let state: [String: Value]
    let libraries: LoomLibraries
    let images: LoomImageSource
    let media: LoomNativeControlFactory
    let meta: [String: Value]
    let buttonTitle: String?
    let buttonTheme: (() -> ModalViewController.Theme)?
    let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    let onClose: () -> Void
}

enum ShareModalLoomLibrary {
    static func make(
        share: ShareObject,
        presentation: TelegramPresentationTheme?,
        completion: ((Bool) -> Void)?,
        analyticsContext: AnalyticsContext?,
        resultCompletion: ((SharePickerResult) -> Void)?,
        forwardJourney: AnalyticsForwardPickerJourney?,
        shareJourney: AnalyticsShareJourney?
    ) -> ShareModalLoomConfig? {
        let context = share.context
        let environment: LoomUIEnvironment?
        if let presentation {
            environment = InputDataUIHooks.shared.loomEnvironment(presentation) ?? (context as? LoomUIContextProviding)?.loomUI
        } else {
            environment = (context as? LoomUIContextProviding)?.loomUI
        }
        guard let environment else { return nil }

        share.presentation = presentation
        var origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContext ?? (share as? ForwardMessagesObject)?.forwardingAnalyticsContext ?? Analytics.shared.unresolvedContext())
        if !origin.isExcluded, origin.scope != nil, let forward = share as? ForwardMessagesObject {
            origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: forward.forwardingAnalyticsContext)
        }
        if let deliveryShare = share as? ShareDeliveryProviding {
            origin = deliveryShare.sharingAnalyticsContext(origin)
        }

        let session = ShareModalSession(
            share: share,
            presentation: presentation,
            origin: origin,
            completion: completion,
            resultCompletion: resultCompletion,
            forwardJourney: forwardJourney,
            shareJourney: shareJourney
        )
        let libraries = session.makeLibraries()

        let isShare = share is ShareLinkObject || share is ShareContactObject || share is ShareMessageObject || share is ShareStoryObject || share is ReplyForwardMessageObject || share is ForwardMessagesObject || share is ShareChatContextResult
        let analyticsId = isShare ? AnalyticsScreen.sharePeerPicker.rawValue : AnalyticsScreen.appPeerPicker.rawValue

        let initialComment = (share as? ShareLinkObject)?.text ?? ""
        let state: [String: Value] = [
            "hasLink": .bool(share.hasLink),
            "hasFolders": .bool(share.hasFolders),
            "hasCaptionView": .bool(share.hasCaptionView),
            "blockCaptionView": .bool(share.blockCaptionView),
            "multipleSelection": .bool(share.multipleSelection),
            "mutableSelection": .bool(share.mutableSelection),
            "alwaysEnableDone": .bool(share.alwaysEnableDone),
            "selectTopics": .bool(share.selectTopics),
            "canSelectCommunity": .bool(share.canSelectCommunity),
            "isForward": .bool(share is ForwardMessagesObject),
            "limit": .int(share.limit ?? 0),
            "placeholderKey": .string(share.searchPlaceholderKey),
            "comment": .string(initialComment),
            "canConfirm": .bool(share.alwaysEnableDone || !share.defaultSelectedIds.isEmpty),
        ]

        let buttonTitle: String? = (!share.hasCaptionView && share.hasInteraction) ? share.interactionOk : nil
        let buttonTheme: (() -> ModalViewController.Theme)? = presentation.map { custom in
            { ModalViewController.Theme(presentation: custom) }
        }

        let modalFactory: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            screen.analyticsContext = origin
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            modal.analyticsContext = origin
            let lifetime = origin.beginPresentation()
            modal.onDeinit = { lifetime.end() }
            return modal
        }

        return ShareModalLoomConfig(
            environment: environment,
            state: state,
            libraries: libraries,
            images: session.avatars,
            media: session.makeMediaFactory(),
            meta: ["analytics": .string(analyticsId)],
            buttonTitle: buttonTitle,
            buttonTheme: buttonTheme,
            modal: modalFactory,
            onClose: { session.handleClose() }
        )
    }
}

private final class ShareTopicIconView: NSView {
    private let topicLayer: InlineStickerItemLayer
    override var isFlipped: Bool { true }

    init(layer: InlineStickerItemLayer) {
        self.topicLayer = layer
        super.init(frame: NSMakeRect(0, 0, 30, 30))
        wantsLayer = true
        topicLayer.superview = self
        topicLayer.frame = NSMakeRect(0, 0, 30, 30)
        self.layer?.addSublayer(topicLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        topicLayer.frame = bounds
    }
}

private final class ShareTopicMediaControl: LoomNativeControl {
    private let container: ShareTopicIconView
    var view: NSView { container }

    init(layer: InlineStickerItemLayer) {
        self.container = ShareTopicIconView(layer: layer)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let size = element.frame.size
        if size.width > 0, size.height > 0, container.frame.size != size {
            container.frame = NSRect(origin: .zero, size: size)
        }
    }
}

private final class ShareSearchControl: LoomNativeTextInput {
    private let search: LoomSearchView
    private let placeholderKey: String
    private let presentation: TelegramPresentationTheme?
    private var lastClearTick: Int = 0
    var view: NSView { search }
    var changed: ((Value) -> Void)?
    var onSubmit: ((String) -> Void)?
    var responder: NSResponder? { search.textInput }

    func shake() {}

    init(placeholderKey: String, presentation: TelegramPresentationTheme?) {
        self.placeholderKey = placeholderKey
        self.presentation = presentation
        self.search = LoomSearchView(frame: .zero, style: Self.makeStyle(placeholderKey: placeholderKey, presentation: presentation))
        search.onText = { [weak self] text in
            guard let self else { return }
            self.changed?(.record(["query": .string(text), "focused": .bool(self.search.state == .focus)]))
        }
        search.onState = { [weak self] state, text, _ in
            guard let self else { return }
            let query = state == .none ? "" : (text ?? "")
            self.blurGeneration &+= 1
            if state == .none, query.isEmpty {
                let generation = self.blurGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    guard let self, self.blurGeneration == generation else { return }
                    self.changed?(.record(["query": .string(""), "focused": .bool(false)]))
                }
                return
            }
            self.changed?(.record(["query": .string(query), "focused": .bool(state == .focus)]))
        }
        search.onCommand = { [weak self] selector in
            guard let self, selector == #selector(NSResponder.insertNewline(_:)), let onSubmit = self.onSubmit else { return false }
            onSubmit(self.search.query)
            return true
        }
    }

    private var blurGeneration = 0

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let clearTick = Int(element.style.value)
        if clearTick != lastClearTick {
            lastClearTick = clearTick
            if !search.query.isEmpty {
                search.setString("")
            }
        }
        let previous = search.style
        let current = Self.makeStyle(placeholderKey: placeholderKey, presentation: presentation)
        if previous.background != current.background || previous.textColor != current.textColor ||
            previous.placeholderColor != current.placeholderColor || previous.placeholder != current.placeholder ||
            previous.searchImage !== current.searchImage || previous.clearImage !== current.clearImage || previous.font != current.font || previous.imageScale != current.imageScale {
            search.style = current
        }
    }

    private static func makeStyle(placeholderKey: String, presentation: TelegramPresentationTheme?) -> LoomSearchView.Style {
        let currentTheme = presentation ?? theme
        let appearance = currentTheme.search
        let placeholder = translate(key: placeholderKey, [])
        return .init(
            background: appearance.backgroundColor.cgColor,
            searchImage: appearance.searchImage,
            clearImage: appearance.clearImage,
            placeholder: placeholder,
            textColor: appearance.textColor,
            placeholderColor: appearance.placeholderColor,
            font: .normal(.text),
            imageScale: currentTheme.scaleFactor
        )
    }
}

private final class SharePopoverAnchor: Control {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseInside() -> Bool {
        guard let window else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
}

private struct TopicIconSpec {
    let fileId: Int64?
    let title: String
    let iconColor: Int32
    let isGeneral: Bool
}

private final class ShareModalSession {
    let share: ShareObject
    let presentation: TelegramPresentationTheme?
    let origin: AnalyticsContext
    let avatars: LoomPeerAvatars
    let context: any AccountContextProtocol

    private let completion: ((Bool) -> Void)?
    private let resultCompletion: ((SharePickerResult) -> Void)?
    private var analyticsShareJourney: AnalyticsShareJourney?
    private var analyticsForwardJourney: AnalyticsForwardPickerJourney?
    private let recipientAction = SharePickerAction()
    private let premiumAction = SharePickerAction()
    private let emoji: ViewController?
    private let emojiPanel = EmojiesPanel()
    private let contextChatInteraction: ChatInteraction
    private let inputContextHelper: InputContextHelper
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?

    private var pickerClosed = false
    private var success = false
    private var deliveryResult: SharePickerResult?
    private var filtersById: [Int32: ChatListFilter] = [0: .allChats]
    private var communityChildPeerIds: [PeerId: Set<PeerId>] = [:]
    private var topicIcons: [String: TopicIconSpec] = [:]
    private var searchControl: ShareSearchControl?
    private var popoverAnchor: Control?
    private weak var lastLoomView: LoomView?
    private var emojiCallback: ((String, String?) -> Void)?
    private var mentionCallback: ((String, Value) -> Void)?
    private var currentCommentState = ChatTextInputState()

    init(
        share: ShareObject,
        presentation: TelegramPresentationTheme?,
        origin: AnalyticsContext,
        completion: ((Bool) -> Void)?,
        resultCompletion: ((SharePickerResult) -> Void)?,
        forwardJourney: AnalyticsForwardPickerJourney?,
        shareJourney: AnalyticsShareJourney?
    ) {
        self.share = share
        self.presentation = presentation
        self.origin = origin
        self.context = share.context
        self.completion = completion
        self.resultCompletion = resultCompletion

        let extraImages = LoomImagePipeline()
        extraImages.register("share:savedMessages") { _, size, _, deliver in
            let currentTheme = presentation ?? theme
            let icon = currentTheme.icons.searchSaved
            let type: EmptyAvatartType = .icon(
                colors: currentTheme.colors.peerColors(5),
                icon: icon,
                iconSize: icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 15), min(50, size.height - 15))),
                cornerRadius: nil
            )
            let disposable = (generateEmptyPhoto(size, type: type, bubble: false) |> deliverOnMainQueue).start(next: { image in
                deliver(image, true)
            })
            return { disposable.dispose() }
        }
        extraImages.register("share:aiBadge") { _, _, _, deliver in
            let bg = (presentation ?? theme).colors.background
            deliver(shareAIBadge(background: bg), true)
            return nil
        }
        self.avatars = LoomPeerAvatars(account: context.account, fallback: extraImages)

        let analyticsPresentation = origin.beginPresentation()
        defer { analyticsPresentation.end() }

        self.emoji = EmojiesController(context, panel: emojiPanel, presentation: presentation)
        self.emoji?.analyticsContext = origin
        self.contextChatInteraction = ChatInteraction(chatLocation: .peer(PeerId(0)), context: context)
        self.contextChatInteraction.inheritedAnalyticsContext = origin
        self.inputContextHelper = InputContextHelper(chatInteraction: contextChatInteraction)

        if let forwardJourney {
            if share is ForwardMessagesObject {
                forwardJourney.restrict(to: origin)
                self.analyticsForwardJourney = forwardJourney
                forwardJourney.pickerOpened()
            } else {
                forwardJourney.discard()
            }
        }
        if let shareJourney {
            if share is ShareDeliveryProviding {
                self.analyticsShareJourney = shareJourney
                shareJourney.pickerOpened()
            } else {
                shareJourney.discard()
            }
        }

        let interactions = EntertainmentInteractions(.emoji, peerId: PeerId(0))
        interactions.sendEmoji = { [weak self] emojiText, _ in
            self?.emojiCallback?(emojiText, nil)
        }
        interactions.sendAnimatedEmoji = { [weak self] sticker, _, _, _, _ in
            let file = sticker.file._parse()
            let text = (file.customEmojiText ?? file.stickerText ?? "😀").fixed
            self?.emojiCallback?(text, String(file.fileId.id))
        }
        emojiPanel.update(with: interactions, chatInteraction: contextChatInteraction)

        contextChatInteraction.movePeerToInput = { [weak self] peer in
            guard let self else { return }
            let textInputState = self.currentCommentState
            guard let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) else { return }
            let inputText = textInputState.inputText
            let name = peer.addressName ?? peer.compactDisplayTitle
            let distance = inputText.distance(from: range.lowerBound, to: range.upperBound)
            let replacementText = name + " "
            let atLength = peer.addressName != nil ? 0 : 1
            let start = max(0, textInputState.selectionRange.lowerBound - distance - atLength)
            let end = min(inputText.utf16.count, textInputState.selectionRange.upperBound)
            let nsText = NSMutableString(string: inputText)
            nsText.replaceCharacters(in: NSMakeRange(start, max(0, end - start)), with: replacementText)
            let updatedText = nsText as String
            let insertedRange = start ..< (start + replacementText.utf16.count)
            var attributes = textInputState.attributes.filter { $0.range.upperBound <= start }
            if peer.addressName == nil {
                attributes.append(.uid(insertedRange.lowerBound ..< max(insertedRange.lowerBound, insertedRange.upperBound - 1), peer.id.id._internalGetInt64Value()))
            }
            let updatedState = ChatTextInputState(inputText: updatedText, selectionRange: insertedRange.upperBound ..< insertedRange.upperBound, attributes: attributes)
            self.currentCommentState = updatedState
            self.contextChatInteraction.update { $0.withUpdatedEffectiveInputState(updatedState) }
            self.mentionCallback?(updatedText, LoomRichText.records(attributes))
        }
    }

    deinit {
        recipientAction.close()
        premiumAction.close()
        contextQueryState?.1.dispose()
        popoverAnchor?.removeFromSuperview()
    }

    func makeMediaFactory() -> LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self else { return nil }
            let source = element.style.image
            if source == "share:search" {
                let control = self.searchControl ?? ShareSearchControl(placeholderKey: self.share.searchPlaceholderKey, presentation: self.presentation)
                control.changed = changed
                self.searchControl = control
                return control
            }
            if source.hasPrefix("share:topic:") {
                let key = String(source.dropFirst("share:topic:".count))
                guard let spec = self.topicIcons[key] else { return nil }
                let size = NSMakeSize(30, 30)
                let layer: InlineStickerItemLayer
                if let fileId = spec.fileId {
                    layer = InlineStickerItemLayer(account: self.context.account, inlinePacksContext: self.context.inlinePacksContext, emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size, playPolicy: .framesCount(1))
                } else {
                    let file = ForumUI.makeIconFile(title: spec.title, iconColor: spec.iconColor, isGeneral: spec.isGeneral)
                    layer = InlineStickerItemLayer(account: self.context.account, file: file, size: size, playPolicy: .playCount(2))
                }
                return ShareTopicMediaControl(layer: layer)
            }
            return nil
        }
    }

    func makeLibraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.share])

        libraries.implementSource("share.folders") { [weak self] _, _, update in
            guard let self else { return {} }
            return self.subscribeFolders(update)
        }
        libraries.implementSource("share.defaults") { [weak self] _, _, update in
            guard let self else { return {} }
            return self.subscribeDefaults(update)
        }
        libraries.implementSource("share.items") { [weak self] args, call, update in
            guard let self else { return {} }
            if let view = call.origin as? LoomView { self.lastLoomView = view }
            let query = args[0].text
            let focused = args[1].isTruthy
            let folderId = Int32(args[2].asInt ?? 0)
            let destKind = args[3].text
            let destPeerId = Int64(args[4].text).map(PeerId.init)
            let destMonoforum = args[5].isTruthy
            let multiple = args[6].isTruthy
            if !query.isEmpty {
                self.analyticsForwardJourney?.searchUsed(if: true)
            }
            return self.subscribeItems(query: query, focused: focused, folderId: folderId, destinationKind: destKind, destinationPeerId: destPeerId, destinationMonoforum: destMonoforum, multiple: multiple, update: update)
        }
        libraries.implementAction("share.copyLink") { [weak self] _, _ in
            guard let self, self.share.hasLink else { return }
            self.share.shareLink()
        }
        libraries.implementAction("share.premiumRequired") { [weak self] args, _ in
            guard let self, let raw = Int64(args[0].text) else { return }
            self.showPremiumRequired(PeerId(raw))
        }
        libraries.implementAction("share.limitReached") { [weak self] _, _ in
            self?.share.limitReached()
        }
        libraries.implementAction("share.sendToAI") { [weak self] args, call in
            let event = args[0].text
            guard let self, !self.pickerClosed, let targetId = args[1].asInt, let content = shareAIContent(self.share), let send = ShareAITargets.send else {
                call.send(event, [.string("failed")])
                return
            }
            let comment = args[2].text.trimmingCharacters(in: .whitespacesAndNewlines)
            call.send(event, [.string("done")])
            send(self.context, Int32(targetId), content, comment)
        }
        libraries.implementAction("share.selectRecipient") { [weak self] args, call in
            let event = args[0].text
            guard let self, let raw = Int64(args[1].text) else {
                call.send(event, [.string("failed")])
                return
            }
            let peerId = PeerId(raw)
            let threadId = args[2].text.isEmpty ? nil : Int64(args[2].text)
            let comment = LoomRichText.state(args[3].text, args[4])
            let activation = Self.parseActivation(args[5].text)
            self.selectRecipient(peerId: peerId, threadId: threadId, comment: comment, activation: activation) { status in
                call.send(event, [.string(status)])
            }
        }
        libraries.implementAction("share.submit") { [weak self] args, call in
            let event = args[0].text
            guard let self else {
                call.send(event, [.record(["status": .string("failed")])])
                return
            }
            let peerIds = (args[1].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            var threadMap: [PeerId: Int64] = [:]
            if case let .record(fields) = args[2] {
                for (key, value) in fields {
                    if let p = Int64(key), let t = Int64(value.text) {
                        threadMap[PeerId(p)] = t
                    }
                }
            }
            let comment = LoomRichText.state(args[3].text, args[4])
            let mode = args[5].text
            let scheduleTimestamp = args[6].asInt ?? 0
            let activation = Self.parseActivation(args[7].text)
            self.submit(peerIds: peerIds, threadIds: threadMap, comment: comment, mode: mode, scheduleTimestamp: scheduleTimestamp, activation: activation) { result in
                call.send(event, [result])
            }
        }
        libraries.implementAction("share.pickScheduleDate") { [weak self] args, call in
            guard let self else { return }
            let event = args[0].text
            AppActions.perform(.featureSelectDate, self.context, (self.context.window, nil, nil, .schedule(self.context.peerId), nil, { date, _ in
                call.send(event, [.int(Int(date.timeIntervalSince1970))])
            }, nil, nil))
        }
        libraries.implementAction("share.showEmoji") { [weak self] args, call in
            guard let self, let view = call.origin as? LoomView, let element = view.element(id: args[1].text) else { return }
            self.lastLoomView = view
            let event = args[0].text
            self.emojiCallback = { text, fileId in
                call.send(event, [.string(text), fileId.map(Value.string) ?? .string("")])
            }
            guard let emoji = self.emoji else { return }
            let anchor = self.anchorControl(in: view)
            anchor.frame = view.rect(of: element)
            showPopover(for: anchor, with: emoji)
        }
        libraries.implementAction("share.tooltip") { [weak self] args, call in
            guard let view = call.origin as? LoomView, let element = view.element(id: args[0].text) else { return }
            self?.lastLoomView = view
            if element.kind == .tokenField {
                guard let target = args.dropFirst(2).first?.asString, let tokenId = Int64(target),
                      let field = view.nativeView(for: element) as? LoomTokenizedView,
                      let rect = field.rect(forToken: tokenId) else { return }
                LoomPlainTooltip.present(for: field, text: args[1].text, rect: rect)
            } else {
                LoomPlainTooltip.present(for: view, text: args[1].text, rect: view.rect(of: element))
            }
        }
        libraries.implementAction("share.updateMentions") { [weak self] args, call in
            guard let self, let view = call.origin as? LoomView else { return }
            self.lastLoomView = view
            let event = args[0].text
            let text = args[1].text
            let entities = args[2]
            let selectedIds = (args[3].asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
            let anchorId = args[4].text
            self.mentionCallback = { updatedText, updatedEntities in
                call.send(event, [.string(updatedText), updatedEntities])
            }
            self.updateMentions(text: text, entities: entities, selectedIds: selectedIds, in: view, anchorId: anchorId)
        }
        libraries.implementAction("share.navigated") { [weak self] args, _ in
            guard let self else { return }
            switch args[0].text {
            case "forum": self.analyticsForwardJourney?.navigated(.forum)
            case "community": self.analyticsForwardJourney?.navigated(.community)
            case "back": self.analyticsForwardJourney?.navigated(.back)
            default: break
            }
        }
        libraries.implementAction("share.resetPending") { [weak self] _, _ in
            self?.recipientAction.reset()
            self?.premiumAction.reset()
        }

        return libraries
    }

    private func anchorControl(in view: LoomView) -> Control {
        let control = popoverAnchor ?? SharePopoverAnchor(frame: .zero)
        if control.superview !== view {
            control.removeFromSuperview()
            view.addSubview(control)
        }
        popoverAnchor = control
        return control
    }

    private func aiTargetsSignal() -> Signal<[ShareAITarget], NoError> {
        if shareAIContent(share) != nil, let list = ShareAITargets.list {
            return list(context)
        }
        return .single([])
    }

    private func subscribeFolders(_ update: @escaping (Value) -> Void) -> () -> Void {
        guard share.hasFolders else {
            filtersById = [0: .allChats]
            update(.record(["ready": .bool(true), "folders": .list([]), "defaultId": .int(0)]))
            return {}
        }
        let signal = combineLatest(
            chatListFilterPreferences(engine: context.engine),
            aiTargetsSignal() |> map { !$0.isEmpty } |> distinctUntilChanged
        ) |> deliverOnMainQueue
        let disposable = signal.start(next: { [weak self] filters, hasTargets in
            guard let self else { return }
            let tabs = ShareAITargets.tabs(filters.list, hasTargets: hasTargets)
            var map: [Int32: ChatListFilter] = [:]
            let records: [Value] = tabs.map { tab in
                let id = ShareUIHooks.shared.chatListFilterId(tab)
                map[id] = tab
                switch tab {
                case .allChats:
                    return .record(["id": .int(Int(id))])
                case let .filter(_, title, _, _):
                    return .record(["id": .int(Int(id)), "title": .string(title.text)])
                }
            }
            if map[0] == nil { map[0] = .allChats }
            self.filtersById = map
            let defaultId = tabs.first.map { Int(ShareUIHooks.shared.chatListFilterId($0)) } ?? 0
            update(.record([
                "ready": .bool(true),
                "folders": .list(records),
                "defaultId": .int(defaultId),
            ]))
        })
        return { disposable.dispose() }
    }

    private func subscribeDefaults(_ update: @escaping (Value) -> Void) -> () -> Void {
        guard !share.defaultSelectedIds.isEmpty else {
            update(.record(["ready": .bool(true), "selected": .list([])]))
            return {}
        }
        let share = self.share
        let selfPeerId = context.peerId
        let signal = context.account.postbox.transaction { transaction -> [Peer] in
            var peers: [Peer] = []
            var seen = Set<PeerId>()
            if let addition = share.additionTopItems {
                for item in addition.items where share.defaultSelectedIds.contains(item.peer.id) {
                    if seen.insert(item.peer.id).inserted {
                        peers.append(item.peer)
                    }
                }
            }
            for peerId in share.defaultSelectedIds {
                if seen.insert(peerId).inserted, let peer = transaction.getPeer(peerId) {
                    peers.append(peer)
                }
            }
            return peers
        } |> deliverOnMainQueue
        let disposable = signal.start(next: { peers in
            let list: [Value] = peers.map { peer in
                let countsTowardLimit = peer.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace
                return .record([
                    "id": .string(String(peer.id.toInt64())),
                    "isSelf": .bool(peer.id == selfPeerId),
                    "title": .string(peer.compactDisplayTitle),
                    "countsTowardLimit": .bool(countsTowardLimit),
                ])
            }
            update(.record(["ready": .bool(true), "selected": .list(list)]))
        })
        return { disposable.dispose() }
    }

    private func subscribeItems(
        query: String,
        focused: Bool,
        folderId: Int32,
        destinationKind: String,
        destinationPeerId: PeerId?,
        destinationMonoforum: Bool,
        multiple: Bool,
        update deliver: @escaping (Value) -> Void
    ) -> () -> Void {
        let scope = destinationPeerId.map { "\(destinationKind):\($0.toInt64())" } ?? ""
        let update: (Value) -> Void = { payload in
            guard case var .record(fields) = payload else {
                deliver(payload)
                return
            }
            fields["scope"] = .string(scope)
            deliver(.record(fields))
        }
        if destinationKind == "forum", let peerId = destinationPeerId {
            return subscribeForumTopics(peerId: peerId, isMonoforum: destinationMonoforum, query: query, update: update)
        }
        if destinationKind == "community", let peerId = destinationPeerId {
            return subscribeCommunityChats(peerId: peerId, query: query, update: update)
        }
        if query.isEmpty {
            if !multiple && focused {
                return subscribeFocusedPeers(update: update)
            }
            return subscribeChatList(folderId: folderId, update: update)
        }
        return subscribeSearch(query: query, folderId: folderId, update: update)
    }

    private func subscribeForumTopics(peerId: PeerId, isMonoforum: Bool, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        var filter = chatListViewForLocation(chatListLocation: isMonoforum ? .savedMessagesChats(peerId: peerId) : .forum(peerId: peerId), location: .Initial(100, nil), filter: nil, account: context.account)
        |> filter { !$0.list.isLoading }
        |> take(1)
        filter = showModalProgress(signal: filter, for: context.window)
        let signal = filter |> map { updateView -> [EngineChatList.Item] in
            let items = updateView.list.items.reversed().filter {
                $0.renderedPeer.peer?._asPeer().canSendMessage(true, threadData: $0.threadData) ?? true
            }
            if query.isEmpty { return items }
            let lower = query.lowercased()
            return items.filter { ($0.threadData?.info.title ?? $0.renderedPeer.chatOrMonoforumMainPeer?._asPeer().displayTitle ?? "").lowercased().contains(lower) }
        } |> deliverOnMainQueue
        let disposable = origin.preservingPresentation(signal).start(next: { [weak self] items in
            guard let self else { return }
            var peerUpdates: [Peer] = []
            let rows: [Value] = items.compactMap { item in
                let threadId: Int64
                switch item.id {
                case let .forum(id): threadId = id
                case let .chatList(pid): threadId = pid.toInt64()
                }
                let title = item.threadData?.info.title ?? item.renderedPeer.chatOrMonoforumMainPeer?._asPeer().displayTitle ?? ""
                var topicMedia = ""
                var avatar = ""
                if let info = item.threadData?.info {
                    let key = "\(peerId.toInt64())_\(threadId)_\(info.icon ?? 0)_\(info.iconColor)"
                    self.topicIcons[key] = TopicIconSpec(fileId: info.icon, title: info.title, iconColor: info.iconColor, isGeneral: threadId == 1)
                    topicMedia = "share:topic:\(key)"
                } else if let mainPeer = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() {
                    peerUpdates.append(mainPeer)
                    avatar = LoomPeerAvatars.name(mainPeer.id)
                }
                return Self.makeRow(
                    id: "topic:\(threadId)",
                    kind: "topic",
                    peerId: String(peerId.toInt64()),
                    threadId: String(threadId),
                    avatar: avatar,
                    topicMedia: topicMedia,
                    title: title,
                    tokenTitle: title,
                    selectable: false,
                    separator: true
                )
            }
            if !peerUpdates.isEmpty { self.avatars.update(peerUpdates) }
            update(self.itemsPayload(rows: rows))
        })
        return { disposable.dispose() }
    }

    private func subscribeCommunityChats(peerId: PeerId, query: String, update: @escaping (Value) -> Void) -> () -> Void {
        context.account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
        let linkedPeerIds: Signal<[PeerId], NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
        |> mapToSignal { cachedData -> Signal<[PeerId], NoError> in
            guard let cachedData = cachedData as? CachedCommunityData else { return .never() }
            return .single(cachedData.linkedPeers.compactMap { $0.peerId == peerId ? nil : $0.peerId })
        }
        |> distinctUntilChanged

        let childPeers: Signal<[Peer], NoError> = linkedPeerIds
        |> mapToSignal { peerIds -> Signal<[Peer], NoError> in
            guard !peerIds.isEmpty else { return .single([]) }
            return self.context.engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
            |> map { peers in peerIds.compactMap { (peers[$0] ?? nil)?._asPeer() } }
        }
        |> take(1)

        let loaded = showModalProgress(signal: childPeers, for: context.window) |> deliverOnMainQueue
        let disposable = origin.preservingPresentation(loaded).start(next: { [weak self] peers in
            guard let self else { return }
            let allowed = peers.filter { !$0.isCommunity && self.share.possibilityPerformTo($0) }
            self.communityChildPeerIds[peerId] = Set(allowed.map(\.id))
            let filtered = query.isEmpty ? allowed : allowed.filter { $0.displayTitle.lowercased().contains(query.lowercased()) }
            self.avatars.update(filtered)
            let rows = filtered.map { peer in
                self.peerRow(peer: peer, renderedPeer: nil, presence: nil, autoDeletion: nil, drawSeparator: true, selectable: true, premiumRequired: false)
            }
            update(self.itemsPayload(rows: rows))
        })
        return { disposable.dispose() }
    }

    private func subscribeFocusedPeers(update: @escaping (Value) -> Void) -> () -> Void {
        let context = self.context
        let share = self.share
        let signal = combineLatest(
            context.account.postbox.loadedPeerWithId(context.peerId),
            context.engine.peers.recentPeers() |> deliverOnPrepareQueue,
            context.engine.peers.recentlySearchedPeers() |> deliverOnPrepareQueue
        ) |> take(1) |> deliverOnMainQueue

        let premiumDisposable = MetaDisposable()
        let disposable = signal.start(next: { [weak self] user, rawTop, rawRecent in
            guard let self else { return }
            let hiddenChats = HiddenChatsContext.context(for: context.account).current
            let recent = rawRecent.filter { hiddenChats.allowsActivity(from: $0.peer.peerId) }
            let top: [Peer]
            switch rawTop {
            case let .peers(peers):
                top = peers.filter { hiddenChats.allowsActivity(from: $0.id) }
            default:
                top = []
            }
            var seen = Set<PeerId>()
            var entries: [(peer: Peer?, rendered: RenderedPeer?, section: String, separator: Bool)] = []
            var allPeers: [Peer] = [user]
            entries.append((user, RenderedPeer(peer: user), "", top.isEmpty && recent.isEmpty))
            seen.insert(user.id)

            if !top.isEmpty {
                entries.append((nil, nil, "popular", false))
                var count = 0
                for peer in top {
                    if !seen.contains(peer.id), canDisplaySharePeer(peer, share: share) {
                        entries.append((peer, RenderedPeer(peer: peer), "", count < 4))
                        allPeers.append(peer)
                        seen.insert(peer.id)
                        count += 1
                    }
                    if count >= 5 { break }
                }
            }
            if !recent.isEmpty {
                entries.append((nil, nil, "recent", false))
                for rendered in recent {
                    if let peer = rendered.peer.chatMainPeer, !seen.contains(peer.id), canDisplaySharePeer(peer, share: share) {
                        entries.append((peer, rendered.peer, "", true))
                        allPeers.append(peer)
                        seen.insert(peer.id)
                    }
                }
            }
            self.avatars.update(allPeers)
            let build: (Set<PeerId>) -> [Value] = { premiumIds in
                var sepIndex = 0
                return entries.map { entry in
                    if let peer = entry.peer {
                        return self.peerRow(peer: peer, renderedPeer: entry.rendered, presence: nil, autoDeletion: nil, drawSeparator: entry.separator, selectable: true, premiumRequired: premiumIds.contains(peer.id))
                    }
                    sepIndex += 1
                    return Self.makeRow(id: "sep:\(sepIndex)", kind: "separator", section: entry.section, selectable: false, separator: false)
                }
            }
            update(self.itemsPayload(rows: build([])))
            self.fetchPremiumRequired(for: Array(seen), disposable: premiumDisposable) { premiumIds in
                update(self.itemsPayload(rows: build(premiumIds)))
            }
        })
        return {
            disposable.dispose()
            premiumDisposable.dispose()
        }
    }

    private func subscribeChatList(folderId: Int32, update: @escaping (Value) -> Void) -> () -> Void {
        let filter = filtersById[folderId] ?? .allChats
        let context = self.context
        let share = self.share
        let presentation = self.presentation

        if ShareAITargets.isFolder(filter) {
            let disposable = (aiTargetsSignal() |> deliverOnMainQueue).start(next: { [weak self] targets in
                guard let self else { return }
                let sorted = ShareAITargets.matching(targets, query: "")
                self.avatars.update(sorted.map(\.peer))
                let rows = sorted.map { self.aiRow($0) }
                update(self.itemsPayload(rows: rows))
            })
            return { disposable.dispose() }
        }

        let chatListSignal = chatListViewForLocation(chatListLocation: .chatList(groupId: .root), location: .Initial(50, nil), filter: filter, account: context.account) |> take(1)
        let fullSignal = chatListSignal |> mapToSignal { view -> Signal<(EngineChatList, [PeerId: PeerStatusStringResult], Peer), NoError> in
            let peerIds = view.list.items.map(\.renderedPeer.peerId)
            let keys = peerIds.map { PostboxViewKey.peer(peerId: $0, components: .all) }
            return combineLatest(context.account.postbox.combinedView(keys: keys), context.account.postbox.loadedPeerWithId(context.peerId))
            |> take(1)
            |> map { values, selfPeer in
                var presences: [PeerId: PeerStatusStringResult] = [:]
                for (_, value) in values.views {
                    if let peerView = value as? PeerView {
                        presences[peerView.peerId] = stringStatus(for: peerView, context: context, theme: .init(presentation?.colors ?? theme.colors))
                    }
                }
                return (view.list, presences, selfPeer)
            }
        } |> deliverOnMainQueue

        let premiumDisposable = MetaDisposable()
        let disposable = fullSignal.start(next: { [weak self] list, presences, selfPeer in
            guard let self else { return }
            let hiddenChats = HiddenChatsContext.context(for: context.account).current
            var rowsSpec: [() -> Value] = []
            var allPeers: [Peer] = [selfPeer]
            var checkPremiumIds: [PeerId] = []
            var seen = Set<PeerId>()
            var sepIndex = 0

            if let addition = share.additionTopItems {
                if !addition.topSeparator.isEmpty {
                    sepIndex += 1
                    let title = addition.topSeparator
                    let idx = sepIndex
                    rowsSpec.append { Self.makeRow(id: "sep:top:\(idx)", kind: "separator", title: title, selectable: false, separator: false) }
                }
                let palette = presentation ?? theme
                let statusTheme = PeerStatusStringTheme(titleColor: palette.colors.text, statusColor: palette.colors.grayText)
                for item in addition.items {
                    allPeers.append(item.peer)
                    let status = NSAttributedString.initialize(string: item.status, color: statusTheme.statusColor, font: statusTheme.statusFont)
                    let title = NSAttributedString.initialize(string: item.peer.displayTitle, color: statusTheme.titleColor, font: statusTheme.titleFont)
                    let result = PeerStatusStringResult(title, status)
                    rowsSpec.append { [weak self] in
                        self?.peerRow(peer: item.peer, renderedPeer: nil, presence: result, autoDeletion: nil, drawSeparator: true, selectable: addition.selectable, premiumRequired: false) ?? .null
                    }
                }
                if !addition.bottomSeparator.isEmpty {
                    sepIndex += 1
                    let title = addition.bottomSeparator
                    let idx = sepIndex
                    rowsSpec.append { Self.makeRow(id: "sep:bot:\(idx)", kind: "separator", title: title, selectable: false, separator: false) }
                }
            }

            if !share.excludePeerIds.contains(selfPeer.id), filter == .allChats {
                seen.insert(selfPeer.id)
                rowsSpec.append { [weak self] in
                    self?.peerRow(peer: selfPeer, renderedPeer: nil, presence: nil, autoDeletion: nil, drawSeparator: true, selectable: true, premiumRequired: false) ?? .null
                }
            }

            var visibleItems: [(main: Peer, peer: Peer, rendered: RenderedPeer, presence: PeerStatusStringResult?, autoDeletion: Int32?, isSecret: Bool)] = []
            for item in list.items.reversed() {
                guard let main = item.renderedPeer.peer?._asPeer(), !seen.contains(main.id) else { continue }
                if !hiddenChats.allowsActivity(from: main.id) { continue }
                guard canDisplaySharePeer(main, share: share), let peer = item.renderedPeer.chatMainPeer?._asPeer() else { continue }
                seen.insert(main.id)
                allPeers.append(peer)
                if let mono = item.renderedPeer.chatOrMonoforumMainPeer?._asPeer() { allPeers.append(mono) }
                if main.id.namespace != Namespaces.Peer.SecretChat && main.id != context.peerId {
                    checkPremiumIds.append(main.id)
                }
                visibleItems.append((main, peer, RenderedPeer(item.renderedPeer), presences[peer.id], item.autoremoveTimeout, main.id.namespace == Namespaces.Peer.SecretChat))
            }

            self.avatars.update(allPeers)
            let build: (Set<PeerId>) -> [Value] = { premiumIds in
                var out: [Value] = rowsSpec.map { $0() }
                for item in visibleItems {
                    if item.isSecret {
                        out.append(self.secretRow(peer: item.peer, secretPeerId: item.main.id, drawSeparator: true))
                    } else {
                        out.append(self.peerRow(peer: item.main, renderedPeer: item.rendered, presence: item.presence, autoDeletion: item.autoDeletion, drawSeparator: true, selectable: true, premiumRequired: premiumIds.contains(item.main.id)))
                    }
                }
                return out
            }
            update(self.itemsPayload(rows: build([])))
            self.fetchPremiumRequired(for: checkPremiumIds, disposable: premiumDisposable) { premiumIds in
                update(self.itemsPayload(rows: build(premiumIds)))
            }
        })
        return {
            disposable.dispose()
            premiumDisposable.dispose()
        }
    }

    private func subscribeSearch(query: String, folderId: Int32, update: @escaping (Value) -> Void) -> () -> Void {
        let context = self.context
        let share = self.share
        let presentation = self.presentation
        let filter = filtersById[folderId] ?? .allChats
        let isAIFolder = ShareAITargets.isFolder(filter)

        var all = query.transformKeyboard
        all.insert(query.lowercased(), at: 0)
        all = all.uniqueElements
        let localPeers = combineLatest(all.map { context.account.postbox.searchPeers(query: $0) }) |> map { $0.reduce([], +) }
        let remotePeers = Signal<([RenderedPeer], Bool), NoError>.single(([], false)) |> then(
            context.engine.contacts.searchRemotePeers(query: query.lowercased()) |> map { ($0.0.map(RenderedPeer.init) + $0.1.map(RenderedPeer.init), true) }
        )

        let searchSignal = combineLatest(localPeers, remotePeers) |> map { local, remoteValue -> ([RenderedPeer], Bool) in
            let (remote, completed) = remoteValue
            let hiddenChats = HiddenChatsContext.context(for: context.account).current
            let strangers = remote.filter { rendered in
                guard let peer = rendered.peer, hiddenChats.showsAsStranger(peer, query: query) else { return false }
                return canDisplaySharePeer(hiddenChatsStrangerPeer(peer), share: share)
            }
            return ((local + remote).filter { hiddenChats.allowsActivity(from: $0.peerId) } + strangers, completed)
        } |> mapToSignal { peers, completed -> Signal<([RenderedPeer], [PeerId: PeerStatusStringResult], Peer, Bool), NoError> in
            let keys = peers.map { PostboxViewKey.peer(peerId: $0.peerId, components: .all) }
            return combineLatest(context.account.postbox.combinedView(keys: keys), context.account.postbox.loadedPeerWithId(context.peerId))
            |> take(1)
            |> map { values, selfPeer in
                var presences: [PeerId: PeerStatusStringResult] = [:]
                for (_, value) in values.views {
                    if let view = value as? PeerView {
                        presences[view.peerId] = stringStatus(for: view, context: context, theme: .init(presentation?.colors ?? theme.colors))
                    }
                }
                return (peers, presences, selfPeer, completed)
            }
        }

        let premiumDisposable = MetaDisposable()
        let disposable = (combineLatest(searchSignal, aiTargetsSignal()) |> deliverOnMainQueue).start(next: { [weak self] searchValues, aiTargets in
            guard let self else { return }
            let (peers, presences, selfPeer, completed) = searchValues
            var seen = Set<PeerId>()
            var allPeers: [Peer] = [selfPeer]
            var checkPremiumIds: [PeerId] = []
            var includeSelf = false

            if (query.isSavedMessagesText || peers.contains(where: { $0.peerId == context.peerId })), !share.excludePeerIds.contains(selfPeer.id) {
                includeSelf = true
                seen.insert(selfPeer.id)
            }

            let matchingAI = isAIFolder ? ShareAITargets.matching(aiTargets, query: query) : []
            allPeers.append(contentsOf: matchingAI.map(\.peer))

            var foundPeers: [(main: Peer, peer: Peer, rendered: RenderedPeer, presence: PeerStatusStringResult?, isSecret: Bool)] = []
            for rendered in peers {
                guard let main = rendered.peer, !seen.contains(main.id), canDisplaySharePeer(main, share: share), let peer = rendered.chatMainPeer else { continue }
                seen.insert(main.id)
                allPeers.append(peer)
                if let mono = rendered.chatOrMonoforumMainPeer { allPeers.append(mono) }
                if main.id.namespace != Namespaces.Peer.SecretChat && main.id != context.peerId {
                    checkPremiumIds.append(main.id)
                }
                foundPeers.append((main, peer, rendered, presences[peer.id], main.id.namespace == Namespaces.Peer.SecretChat))
            }

            self.avatars.update(allPeers)
            let build: (Set<PeerId>) -> [Value] = { premiumIds in
                var rows: [Value] = []
                if includeSelf {
                    rows.append(self.peerRow(peer: selfPeer, renderedPeer: nil, presence: nil, autoDeletion: nil, drawSeparator: true, selectable: true, premiumRequired: false))
                }
                for target in matchingAI {
                    rows.append(self.aiRow(target))
                }
                for item in foundPeers {
                    if item.isSecret {
                        rows.append(self.secretRow(peer: item.peer, secretPeerId: item.main.id, drawSeparator: true))
                    } else {
                        rows.append(self.peerRow(peer: item.main, renderedPeer: item.rendered, presence: item.presence, autoDeletion: nil, drawSeparator: true, selectable: true, premiumRequired: premiumIds.contains(item.main.id)))
                    }
                }
                return rows
            }
            update(self.itemsPayload(rows: build([]), ready: completed))
            self.fetchPremiumRequired(for: checkPremiumIds, disposable: premiumDisposable) { premiumIds in
                update(self.itemsPayload(rows: build(premiumIds), ready: completed))
            }
        })
        return {
            disposable.dispose()
            premiumDisposable.dispose()
        }
    }

    private func fetchPremiumRequired(for ids: [PeerId], disposable: MetaDisposable, completion: @escaping (Set<PeerId>) -> Void) {
        guard !context.isPremium, !ids.isEmpty else {
            disposable.set(nil)
            return
        }
        let signal = context.engine.peers.isPremiumRequiredToContact(ids) |> deliverOnMainQueue
        disposable.set(signal.startStrict(next: { map in
            let required = Set(map.keys)
            if !required.isEmpty {
                completion(required)
            }
        }))
    }

    private func itemsPayload(rows: [Value], ready: Bool = true) -> Value {
        var childrenMap: [String: Value] = [:]
        for (communityId, children) in communityChildPeerIds {
            childrenMap[String(communityId.toInt64())] = .list(children.map { .string(String($0.toInt64())) })
        }
        return .record([
            "ready": .bool(ready || !rows.isEmpty),
            "rows": .list(rows),
            "communityChildren": .record(childrenMap),
        ])
    }

    private func aiRow(_ target: ShareAITarget) -> Value {
        Self.makeRow(
            id: "ai:\(target.id)",
            kind: "ai",
            aiId: Int(target.id),
            avatar: LoomPeerAvatars.name(target.peer.id),
            title: target.peer.displayTitle,
            tokenTitle: target.peer.compactDisplayTitle,
            status: target.status,
            photoBadge: target.badge ? "share:aiBadge" : "",
            selectable: false,
            separator: true
        )
    }

    private func secretRow(peer: Peer, secretPeerId: PeerId, drawSeparator: Bool) -> Value {
        let idStr = String(secretPeerId.toInt64())
        let isSelf = peer.id == context.peerId
        return Self.makeRow(
            id: "secret:\(idStr)",
            kind: "secret",
            peerId: idStr,
            avatar: isSelf ? "share:savedMessages" : LoomPeerAvatars.name(peer.id),
            title: peer.displayTitle,
            tokenTitle: peer.compactDisplayTitle,
            isSelf: isSelf,
            selectable: true,
            separator: drawSeparator,
            countsTowardLimit: secretPeerId.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace
        )
    }

    private func peerRow(peer: Peer, renderedPeer: RenderedPeer?, presence: PeerStatusStringResult?, autoDeletion: Int32?, drawSeparator: Bool, selectable: Bool, premiumRequired: Bool) -> Value {
        let palette = presentation ?? theme
        let isSelf = peer.id == context.peerId
        let idStr = String(peer.id.toInt64())
        let monoforumMain = renderedPeer?.chatOrMonoforumMainPeer
        let displayTitle = peer.isMonoForum ? (monoforumMain?.displayTitle ?? peer.displayTitle) : peer.displayTitle
        let status = share.statusString(peer, presence: presence, autoDeletion: autoDeletion) ?? ""
        let style = share.statusStyle(peer, presence: presence, autoDeletion: autoDeletion)
        let statusColor = style.foregroundColor == palette.colors.accent ? "accent" : "secondary"

        var badge = ""
        var mark = ""
        var markWidth = 16
        var leftMark = ""
        if !isSelf {
            if peer.isScam {
                badge = "icon.peerScam"
            } else if peer.isFake {
                badge = "icon.peerFake"
            } else if peer.emojiStatus != nil {
                mark = "peerStatus:\(idStr)"
                markWidth = peer.isVerified ? 34 : 16
            } else if peer.isVerified {
                badge = "icon.peerVerified"
            } else if peer.isPremium {
                badge = "icon.peerPremium"
            }
            if peer.verificationIconFileId != nil {
                leftMark = "peerStatus:\(idStr):left"
            }
        }
        let paid = (share.messagesCount > 0 && !isSelf) ? peer.sendPaidMessageStars.map { LoomPeerAvatars.paidBadge($0.value.prettyNumber) } : nil
        let isForum = TelegramUtilsHooks.shared.peerIsForum(peer) || (peer.groupAccess.canManageDirect && peer.isMonoForum)
        let countsTowardLimit = peer.id.namespace._internalGetInt32Value() != ChatListFilterPeerCategories.Namespace

        return Self.makeRow(
            id: "peer:\(idStr)",
            kind: "peer",
            peerId: idStr,
            avatar: isSelf ? "share:savedMessages" : LoomPeerAvatars.name(peer.id),
            title: displayTitle,
            tokenTitle: peer.compactDisplayTitle,
            status: status,
            statusColor: statusColor,
            badge: badge,
            mark: mark,
            markWidth: markWidth,
            leftMark: leftMark,
            isSelf: isSelf,
            isVerified: !isSelf && peer.isVerified,
            paidBadge: paid?.name ?? "",
            paidWidth: paid?.width ?? 0,
            monoforum: peer.isMonoForum,
            selectable: selectable,
            separator: drawSeparator,
            isCommunity: peer.isCommunity,
            isForum: isForum,
            isMonoforum: peer.isMonoForum,
            premiumRequired: premiumRequired,
            countsTowardLimit: countsTowardLimit
        )
    }

    private static let rowShape = LoomShape.builder([
        "aiId", "avatar", "badge", "countsTowardLimit", "id", "isCommunity", "isForum", "isMonoforum", "isSelf", "isVerified",
        "kind", "leftMark", "mark", "markWidth", "monoforum", "paidBadge", "paidWidth", "peerId",
        "photoBadge", "premiumRequired", "section", "selectable", "separator", "status", "statusColor",
        "threadId", "title", "tokenTitle", "topicMedia",
    ])

    private static func makeRow(
        id: String,
        kind: String,
        peerId: String = "",
        threadId: String = "",
        aiId: Int = 0,
        avatar: String = "",
        topicMedia: String = "",
        title: String = "",
        tokenTitle: String = "",
        status: String = "",
        statusColor: String = "secondary",
        badge: String = "",
        mark: String = "",
        markWidth: Int = 16,
        leftMark: String = "",
        isSelf: Bool = false,
        isVerified: Bool = false,
        photoBadge: String = "",
        paidBadge: String = "",
        paidWidth: Int = 0,
        monoforum: Bool = false,
        section: String = "",
        selectable: Bool = true,
        separator: Bool = true,
        isCommunity: Bool = false,
        isForum: Bool = false,
        isMonoforum: Bool = false,
        premiumRequired: Bool = false,
        countsTowardLimit: Bool = true
    ) -> Value {
        rowShape.make([
            .int(aiId), .string(avatar), .string(badge), .bool(countsTowardLimit), .string(id), .bool(isCommunity), .bool(isForum), .bool(isMonoforum), .bool(isSelf), .bool(isVerified),
            .string(kind), .string(leftMark), .string(mark), .int(markWidth), .bool(monoforum), .string(paidBadge), .int(paidWidth), .string(peerId),
            .string(photoBadge), .bool(premiumRequired), .string(section), .bool(selectable), .bool(separator), .string(status), .string(statusColor),
            .string(threadId), .string(title), .string(tokenTitle), .string(topicMedia),
        ])
    }

    private static func parseActivation(_ text: String) -> AnalyticsForwardPickerJourney.Spec.Activation? {
        switch text {
        case "rowAction": return .rowAction
        case "returnKey": return .returnKey
        case "sendButton": return .sendButton
        case "sendMenu": return .sendMenu
        case "numberShortcut": return .numberShortcut
        case "savedMessagesShortcut": return .savedMessagesShortcut
        default: return nil
        }
    }

    private func actionAnalyticsContext(peerId: PeerId) -> AnalyticsContext {
        Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin).restricting(peerId: peerId)
    }

    private func showPremiumRequired(_ peerId: PeerId) {
        guard !pickerClosed else { return }
        let context = self.context
        let actionOrigin = actionAnalyticsContext(peerId: peerId)
        premiumAction.start(context: actionOrigin, request: { [weak self] in
            self?.analyticsShareJourney?.blocked(.premiumRequired)
            self?.analyticsForwardJourney?.blocked(.premiumRequired)
            return context.account.postbox.loadedPeerWithId(peerId)
        }, next: { [weak self] peer in
            guard let self, !self.pickerClosed else { return }
            let peerOrigin = actionOrigin.restricting(peerId: peer.id)
            let lifetime = peerOrigin.beginPresentation()
            let consumed = Atomic(value: false)
            showModalText(for: context.window, text: L.peer.forwardPremiumRequired(peer.compactDisplayTitle), button: L.alert.learnMore, callback: { [weak self] _ in
                withExtendedLifetime(lifetime) {
                    guard let self, !self.pickerClosed, !consumed.swap(true) else { return }
                    FeatureNavigationAppActions.showPremiumBoardingObserved(context, context.window, nil, false, nil, analyticsContext: peerOrigin)
                }
            })
        }, error: { _ in }, completed: {})
    }

    private static func unstartedStatus(_ start: SharePickerActionStart) -> String? {
        switch start {
        case .started: return nil
        case .busy: return "busy"
        case .closed, .cancelled: return "cancelled"
        }
    }

    private func selectRecipient(peerId: PeerId, threadId: Int64?, comment: ChatTextInputState, activation: AnalyticsForwardPickerJourney.Spec.Activation?, reply: @escaping (String) -> Void) {
        guard !pickerClosed else {
            reply("cancelled")
            return
        }
        let context = self.context
        let actionOrigin = actionAnalyticsContext(peerId: peerId)
        let start = recipientAction.start(context: actionOrigin, request: {
            let perform: ([PeerId: StarsAmount]) -> Signal<PerformOutcome, String> = { [weak self] paid in
                guard let self, !self.pickerClosed else { return .single(.cancelled) }
                return self.performShare(to: [peerId], threadId: threadId, comment: comment, sendPaidMessageStars: paid, analyticsContext: actionOrigin, activation: activation)
            }
            guard self.share is ShareDeliveryProviding else { return perform([:]) }
            return combineLatest(queue: .mainQueue(), self.sharePaidMessageStars([peerId]), context.starsContext.state |> take(1))
            |> take(1)
            |> castError(String.self)
            |> mapToSignal { [weak self] paid, starsState -> Signal<PerformOutcome, String> in
                guard let self, !self.pickerClosed else { return .single(.cancelled) }
                return self.confirmSharePayment(paid, comment: comment, origin: actionOrigin, starsState: starsState, cancelled: .cancelled, perform: perform)
            }
        }, next: { [weak self] outcome in
            guard let self, !self.pickerClosed else { return }
            switch outcome {
            case .done:
                self.success = true
                reply("done")
            case .incomplete:
                self.success = false
                reply("incomplete")
            case .cancelled:
                reply("cancelled")
            }
        }, error: { [weak self] error in
            guard let self, !self.pickerClosed else { return }
            let lifetime = actionOrigin.beginPresentation()
            alert(for: context.window, info: error, onDeinit: {
                withExtendedLifetime(lifetime) {}
            })
            reply("error")
        }, completed: { [weak self] in
            guard let self, !self.pickerClosed else { return }
            reply("failed")
        })
        if let status = Self.unstartedStatus(start) {
            reply(status)
        }
    }

    private func submit(
        peerIds: [PeerId],
        threadIds: [PeerId: Int64],
        comment: ChatTextInputState,
        mode: String,
        scheduleTimestamp: Int,
        activation: AnalyticsForwardPickerJourney.Spec.Activation?,
        reply: @escaping (Value) -> Void
    ) {
        guard !pickerClosed else {
            reply(.record(["status": .string("cancelled")]))
            return
        }
        if !threadIds.isEmpty {
            for (k, v) in threadIds { share.threadIds[k] = v }
        }
        share.withoutSound = (mode == "silent")
        share.scheduleDate = (mode == "schedule" && scheduleTimestamp > 0) ? Date(timeIntervalSince1970: TimeInterval(scheduleTimestamp)) : nil

        let account = context.account
        let context = self.context
        var actionOrigin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
        for id in peerIds { actionOrigin = actionOrigin.restricting(peerId: id) }

        let start = recipientAction.start(context: actionOrigin, request: { [weak self] in
            guard let self, !self.pickerClosed else { return Signal<SubmitOutcome, String>.complete() }
            self.analyticsShareJourney?.retryIfBlocked()

            let peerAndData: Signal<[(TelegramChannel, CachedChannelData?)], NoError> = account.postbox.transaction { transaction in
                var result: [(TelegramChannel, CachedChannelData?)] = []
                for id in peerIds {
                    if let peer = transaction.getPeer(id) as? TelegramChannel {
                        result.append((peer, transaction.getPeerCachedData(peerId: id) as? CachedChannelData))
                    }
                }
                return result
            } |> deliverOnMainQueue

            let signal = peerAndData |> mapToSignal { peerAndData in
                account.postbox.unsentMessageIdsView() |> take(1) |> map {
                    (peerAndData, Set($0.ids.map { $0.peerId }))
                }
            } |> deliverOnMainQueue

            return combineLatest(queue: .mainQueue(), signal, context.starsContext.state |> take(1), self.sharePaidMessageStars(peerIds))
            |> take(1)
            |> castError(String.self)
            |> mapToSignal { [weak self] values -> Signal<SubmitOutcome, String> in
                guard let self, !self.pickerClosed else { return .complete() }
                let (peerAndData, unsentIds) = values.0
                let starsState = values.1
                var submitOrigin = actionOrigin
                for (peer, _) in peerAndData { submitOrigin = submitOrigin.restricting(peerId: peer.id) }
                let delivery = submitOrigin.beginPresentation()
                defer { delivery.end() }

                let share = self.share
                let commentText = comment.inputText

                enum FailedTarget {
                    case token
                    case comment
                }
                struct FailedReason {
                    let peerId: PeerId
                    var waitSeconds: Int32? = nil
                    let target: FailedTarget
                    let analyticsBlocker: AnalyticsShareJourney.Spec.LastBlocker?
                }

                var failed: [FailedReason] = []
                let sendPaidMessageStars = values.2

                if !(share is ShareSelectCallbackObject) {
                    for (peer, cachedData) in peerAndData {
                        if case let .group(info) = peer.info {
                            if info.flags.contains(.slowModeEnabled) && (peer.adminRights == nil && !peer.flags.contains(.isCreator)) {
                                if let cachedData, let validUntil = cachedData.slowModeValidUntilTimestamp, validUntil > context.timestamp {
                                    failed.append(FailedReason(peerId: peer.id, waitSeconds: validUntil - context.timestamp, target: .token, analyticsBlocker: .slowModeWait))
                                }
                                if !commentText.isEmpty {
                                    failed.append(FailedReason(peerId: peer.id, target: .comment, analyticsBlocker: .slowModeComment))
                                }
                                if unsentIds.contains(peer.id) {
                                    failed.append(FailedReason(peerId: peer.id, target: .token, analyticsBlocker: .pendingMessages))
                                }
                            }
                        }
                    }
                }

                if let last = failed.last {
                    if let blocker = last.analyticsBlocker { self.analyticsShareJourney?.blocked(blocker) }
                    let targetName: String
                    switch last.target {
                    case .comment: targetName = "comment"
                    case .token: targetName = "token"
                    }
                    return .single(.blocked(
                        failedIds: failed.map { String($0.peerId.toInt64()) },
                        target: targetName,
                        targetId: String(last.peerId.toInt64()),
                        waitSeconds: last.waitSeconds
                    ))
                }

                let runInvoke: ([PeerId: StarsAmount]) -> Signal<SubmitOutcome, String> = { [weak self] paid in
                    guard let self, !self.pickerClosed else { return .complete() }
                    return self.performShare(to: peerIds, threadId: nil, comment: comment, sendPaidMessageStars: paid, analyticsContext: submitOrigin, activation: activation)
                    |> map { outcome -> SubmitOutcome in
                        switch outcome {
                        case .done: return .done
                        case .incomplete: return .incomplete
                        case .cancelled: return .cancelled
                        }
                    }
                }

                return self.confirmSharePayment(sendPaidMessageStars, comment: comment, origin: submitOrigin, starsState: starsState, cancelled: .cancelled, perform: runInvoke)
            }
        }, next: { [weak self] outcome in
            guard let self, !self.pickerClosed else { return }
            switch outcome {
            case .done:
                self.emoji?.popover?.hide()
                self.success = true
                if !peerIds.isEmpty {
                    showModalText(for: context.window, text: self.share.successText)
                }
                reply(.record(["status": .string("done")]))
            case .incomplete:
                self.success = false
                reply(.record(["status": .string("incomplete")]))
            case .cancelled:
                reply(.record(["status": .string("cancelled")]))
            case let .blocked(failedIds, target, targetId, waitSeconds):
                reply(.record([
                    "status": .string("blocked"),
                    "failedIds": .list(failedIds.map(Value.string)),
                    "target": .string(target),
                    "targetId": .string(targetId),
                    "waitSeconds": waitSeconds.map { .int(Int($0)) } ?? .null,
                ]))
            }
        }, error: { [weak self] error in
            guard let self, !self.pickerClosed else { return }
            let lifetime = actionOrigin.beginPresentation()
            alert(for: context.window, info: error, onDeinit: {
                withExtendedLifetime(lifetime) {}
            })
            reply(.record(["status": .string("error")]))
        }, completed: { [weak self] in
            guard let self, !self.pickerClosed else { return }
            reply(.record(["status": .string("failed")]))
        })
        if let status = Self.unstartedStatus(start) {
            reply(.record(["status": .string(status)]))
        }
    }

    private enum PerformOutcome {
        case done
        case incomplete
        case cancelled
    }

    private enum SubmitOutcome {
        case done
        case incomplete
        case cancelled
        case blocked(failedIds: [String], target: String, targetId: String, waitSeconds: Int32?)
    }

    private func sharePaidMessageStars(_ ids: [PeerId]) -> Signal<[PeerId: StarsAmount], NoError> {
        guard !(share is ShareSelectCallbackObject) else { return .single([:]) }
        let account = context.account
        let engine = context.engine
        return account.postbox.transaction { transaction -> ([PeerId: StarsAmount], [PeerId]) in
            var prices: [PeerId: StarsAmount] = [:]
            var unresolved: [PeerId] = []
            for id in ids where id != account.peerId {
                guard let peer = transaction.getPeer(id) else { continue }
                if let channel = peer as? TelegramChannel {
                    if case .group = channel.info, channel.adminRights == nil, !channel.flags.contains(.isCreator),
                       let price = channel.sendPaidMessageStars, price.value > 0 {
                        prices[id] = price
                    }
                } else if case let .stars(price)? = localRequirementToContact(peer: peer, cachedData: transaction.getPeerCachedData(peerId: id)) {
                    if let price, price.value > 0 {
                        prices[id] = price
                    } else if price == nil, peer.isPremium {
                        unresolved.append(id)
                    }
                }
            }
            return (prices, unresolved)
        }
        |> mapToSignal { prices, unresolved -> Signal<[PeerId: StarsAmount], NoError> in
            guard !unresolved.isEmpty else { return .single(prices) }
            return engine.peers.isPremiumRequiredToContact(unresolved)
            |> take(1)
            |> timeout(15, queue: .mainQueue(), alternate: .single([:]))
            |> map { requirements in
                var prices = prices
                for (id, requirement) in requirements {
                    if case let .stars(price) = requirement, price.value > 0 {
                        prices[id] = price
                    }
                }
                return prices
            }
        }
    }

    private func confirmSharePayment<Outcome>(_ prices: [PeerId: StarsAmount], comment: ChatTextInputState, origin: AnalyticsContext, starsState: StarsContext.State?, cancelled: Outcome, perform: @escaping ([PeerId: StarsAmount]) -> Signal<Outcome, String>) -> Signal<Outcome, String> {
        let perMessage = prices.values.reduce(Int64(0)) { $0 + $1.value }
        guard perMessage > 0 else { return perform(prices) }
        let messagesCount = (share as? ShareDeliveryProviding)?.outgoingMessageCount(comment: comment) ?? (share.messagesCount + (comment.inputText.isEmpty ? 0 : 1))
        guard messagesCount > 0 else { return perform(prices) }
        let total = perMessage * Int64(messagesCount)
        let amount = L.star.listItemCount(Int(total))
        let messages = L.chat.payStarsConfirmMessages(messagesCount)
        let info = L.share.payConfirmText(L.share.payConfirmUserCount(prices.count), amount, messages)
        let context = self.context
        analyticsShareJourney?.paymentConfirmationOpened()
        return origin.preservingPresentation(sharePickerConfirmation(context: origin, window: context.window, header: L.chat.payStarsConfirmTitle, information: info, ok: L.chat.payStarsConfirmPay(messagesCount)))
        |> afterDisposed { [journey = analyticsShareJourney] in journey?.paymentConfirmationEnded() }
        |> castError(String.self)
        |> mapToSignal { [weak self] confirmed -> Signal<Outcome, String> in
            guard let self, !self.pickerClosed else { return .single(cancelled) }
            let presentation = origin.beginPresentation()
            defer { presentation.end() }
            self.analyticsShareJourney?.paymentConfirmationResolved(confirmed: confirmed)
            guard confirmed else { return .single(cancelled) }
            if let balance = context.starsContext.currentState ?? starsState, balance.balance.value < total {
                self.analyticsShareJourney?.blocked(.insufficientBalance)
                self.analyticsShareJourney?.topUpOpened()
                AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, total, origin))
                return .single(cancelled)
            }
            return perform(prices)
        }
    }

    private func performShare(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext, activation: AnalyticsForwardPickerJourney.Spec.Activation?) -> Signal<PerformOutcome, String> {
        let share = self.share
        if let forward = share as? ForwardMessagesObject, peerIds.count == 1, let peerId = peerIds.first {
            let restricted = analyticsContext.restricting(peerId: peerId)
            let presentation = restricted.beginPresentation()
            defer { presentation.end() }
            let journey = analyticsForwardJourney
            let submissionEnded = journey?.beginSubmission(topic: threadId != nil, activation: activation)
            return restricted.preservingPresentation(forward.performObserved(to: peerId, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars))
            |> mapToSignal { [weak self] result -> Signal<PerformOutcome, String> in
                guard let self, !self.pickerClosed else { return .complete() }
                let lifetime = restricted.beginPresentation()
                defer { lifetime.end() }
                let successful: Bool
                switch result {
                case .draftPrepared: journey?.complete(.draftPrepared); self.deliveryResult = .draftPrepared; successful = true
                case .destinationReady: journey?.complete(.destinationReady); self.deliveryResult = .destinationReady; successful = true
                case .accepted: journey?.complete(.accepted); self.deliveryResult = .accepted; successful = true
                case .partiallyAccepted: journey?.complete(.partiallyAccepted); self.deliveryResult = .partiallyAccepted; successful = false
                case .rejected: journey?.complete(.rejected); self.deliveryResult = .rejected; successful = false
                case .sourceUnavailable: journey?.complete(.sourceUnavailable); self.deliveryResult = .sourceUnavailable; successful = false
                case .targetUnavailable: journey?.complete(.targetUnavailable); self.deliveryResult = .targetUnavailable; successful = false
                case .acceptanceUnknown, .completionUnknown: journey?.complete(.acceptanceUnknown); self.deliveryResult = .unknown; successful = false
                case .restricted: journey?.blocked(.pollRestriction); return .complete()
                }
                if successful { return .single(.done) }
                let alertLifetime = restricted.beginPresentation()
                self.success = false
                alert(for: share.context.window, info: L.share.incompleteDelivery, onDeinit: {
                    withExtendedLifetime(alertLifetime) {}
                })
                return .single(.incomplete)
            }
            |> mapError { error in journey?.operationFailed(); return error }
            |> afterDisposed { submissionEnded?() }
        }

        if let deliveryShare = share as? ShareDeliveryProviding {
            var restricted = deliveryShare.sharingAnalyticsContext(analyticsContext)
            for peerId in peerIds { restricted = restricted.restricting(peerId: peerId) }
            let presentation = restricted.beginPresentation()
            defer { presentation.end() }
            let journey = analyticsShareJourney
            journey?.submitted()
            return deliveryShare.performWithResults(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars, analyticsContext: restricted)
            |> map { [weak self] results in
                guard let self, !self.pickerClosed else { return .cancelled }
                let result = SharePickerResult(deliveries: results)
                self.deliveryResult = result
                switch result {
                case .accepted: journey?.complete(.accepted)
                case .partiallyAccepted: journey?.complete(.partiallyAccepted)
                case .rejected: journey?.complete(.rejected)
                case .unknown: journey?.complete(.unknown)
                case .draftPrepared, .destinationReady, .sourceUnavailable, .targetUnavailable, .cancelled, .dispatched: journey?.discard()
                }
                if result == .accepted { return .done }
                let lifetime = restricted.beginPresentation()
                self.success = false
                alert(for: share.context.window, info: L.share.incompleteDelivery, onDeinit: {
                    withExtendedLifetime(lifetime) {}
                })
                return .incomplete
            }
            |> afterDisposed {
                journey?.submissionEnded()
            }
        }

        return Signal { [weak self] subscriber in
            guard let self, !self.pickerClosed else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            let signal = share.perform(to: peerIds, threadId: threadId, comment: comment, sendPaidMessageStars: sendPaidMessageStars)
            guard !self.pickerClosed else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            return analyticsContext.preservingPresentation(signal).start(error: { error in
                subscriber.putError(error)
            }, completed: {
                subscriber.putNext(.done)
                subscriber.putCompletion()
            })
        }
    }

    private func updateMentions(text: String, entities: Value, selectedIds: [PeerId], in view: LoomView, anchorId: String) {
        let state = LoomRichText.state(text, entities)
        currentCommentState = state
        contextChatInteraction.update { $0.withUpdatedEffectiveInputState(state) }

        let anchor = anchorControl(in: view)
        if let element = view.element(id: anchorId) {
            anchor.frame = view.rect(of: element)
        }
        let applyResult: (ChatPresentationInputQueryResult?) -> Void = { [weak self, weak view, weak anchor] result in
            guard let self, let view, let anchor else { return }
            self.inputContextHelper.context(with: result, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: true)
        }

        guard let (possibleQueryRange, possibleTypes, _) = textInputStateContextQueryRangeAndType(state, includeContext: false),
              possibleTypes.contains(.mention) else {
            contextQueryState?.1.dispose()
            contextQueryState = nil
            applyResult(nil)
            return
        }

        let groupPeers = selectedIds.compactMap { avatars.peer($0) }.filter { $0.isGroup || $0.isSupergroup }
        let query = String(text[possibleQueryRange])
        if let (updatedState, updatedSignal) = chatContextQueryForSearchMention(chatLocations: groupPeers.map { .peer($0.id) }, .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context) {
            contextQueryState?.1.dispose()
            var previousResult: ChatPresentationInputQueryResult?
            contextQueryState = (updatedState, (updatedSignal |> deliverOnMainQueue).start(next: { transform in
                previousResult = transform(previousResult)
                applyResult(previousResult)
            }))
        } else {
            contextQueryState?.1.dispose()
            contextQueryState = nil
            applyResult(nil)
        }
    }

    func handleClose() {
        guard !pickerClosed else { return }
        pickerClosed = true
        let presentation = origin.beginPresentation()
        defer { presentation.end() }
        if deliveryResult == nil {
            analyticsShareJourney?.cancel()
            analyticsForwardJourney?.cancel()
        }
        recipientAction.close()
        premiumAction.close()
        emoji?.popover?.hide()
        contextQueryState?.1.dispose()
        contextQueryState = nil
        if let view = lastLoomView, let anchor = popoverAnchor {
            inputContextHelper.context(with: nil, for: view, relativeView: anchor, position: .above, selectIndex: nil, animated: false)
        }
        popoverAnchor?.removeFromSuperview()
        popoverAnchor = nil
        if share.emptyPerformOnClose {
            _ = share.perform(to: [], threadId: nil).start()
        }
        resultCompletion?(deliveryResult ?? (success ? .dispatched : .cancelled))
        completion?(success)
    }
}
