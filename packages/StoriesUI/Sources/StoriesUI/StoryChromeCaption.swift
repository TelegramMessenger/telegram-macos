import LoomSignalBridge
import PlatformServices
import FoundationUtils
import SwiftSignalKit
import TelegramCore
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineText
import InputView
import Foundation; import InputTextView
import ChatModeTypes
import ChatCore

struct StoryChromeRepostContent: Equatable {
    let name: String
    let channel: Bool
    let group: Bool
    let storyId: EngineStoryId?

    init(_ info: EngineStoryItem.ForwardInfo) {
        switch info {
        case let .known(peer, id, _):
            let value = peer._asPeer()
            name = value.compactDisplayTitle
            channel = value.isChannel
            group = !value.isUser && !channel
            storyId = EngineStoryId(peerId: peer.id, id: id)
        case let .unknown(title, _):
            name = title
            channel = false
            group = false
            storyId = nil
        }
    }
}

final class StoryCaptionLinkHover {
    private var target: String?
    private var timer: SwiftSignalKit.Timer?
    private let request = MetaDisposable()
    var closed = false { didSet { stop() } }

    deinit { stop() }

    private func stop() {
        timer?.invalidate()
        timer = nil
        request.set(nil)
    }

    func move(target: String?, view: LoomView, interactions: TextViewInteractions, value: @escaping (String) -> Any?) {
        guard target != self.target else { return }
        stop()
        self.target = target
        guard let target, !closed, interactions.longHoverOnLink != nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self, weak view] timer in
            guard let self, let view, self.timer === timer, self.target == target, let link = value(target), !LoomMenuPresenter.isShown else { return }
            request.set(interactions.longHoverOnLink?(link, view))
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }
}

func storyEntities(_ text: String, _ entities: [MessageTextEntity]) -> Value {
    let colors = entities.flatMap { entity -> [Value] in
        guard case let .Pre(language) = entity.type else { return [] }
        return codeSyntaxColors(text, NSRange(entity.range), language, look: darkAppearance).map { range, color in
            .record(["offset": .int(range.location), "length": .int(range.length), "color": .string(StoryStreamHex.rgba(color))])
        }
    }
    return .list((LoomInputRichText.displayRecords(entities).asList ?? []) + colors)
}

struct StoryCaptionRepost {
    let name: String
    let channel: Bool
    let group: Bool
    private(set) var text: String
    private(set) var textVisible: Bool

    init(name: String, channel: Bool, group: Bool, placeholder: String, loadsText: Bool) {
        self.name = name
        self.channel = channel
        self.group = group
        text = placeholder
        textVisible = loadsText
    }

    mutating func load(_ loaded: String?) {
        if let loaded { text = loaded }
        textVisible = loaded?.isEmpty == false
    }

    var record: Value {
        .record([
            "name": .string(name),
            "channel": .bool(channel),
            "group": .bool(group),
            "text": .string(text),
            "textVisible": .bool(textVisible)
        ])
    }
}

final class StoryChromeCaptionState {
    var value: ChatTextSpans?
    var fields: LoomRecord?
    var emojis: [FrameSourceRegistration] = []
    var width: CGFloat = -1
    var interactions = TextViewInteractions()
    var repost: StoryCaptionRepost?
    var repostContent: StoryChromeRepostContent?
    let repostDisposable = MetaDisposable()

    deinit {
        repostDisposable.dispose()
    }

    func link(_ target: String) -> Any? {
        guard let start = Int(target), let value else { return nil }
        if let link = value.links.first(where: { $0.range.location == start }) { return link.value }
        return value.marks.lazy.compactMap { range, mark -> Any? in
            guard range.location == start, case let .formattedDate(date) = mark else { return nil }
            return date
        }.first
    }

    func code(_ target: String) -> String? {
        guard let value, let start = Int(target.dropFirst(4)) else { return nil }
        return value.marks.first { range, mark in
            guard range.location == start, case .pre = mark else { return false }
            return true
        }.flatMap { value.substring($0.range) }
    }
}

extension StoryChromeView {
    func setCaption(text: String, entities: [MessageTextEntity], revealed: Bool, animated: Bool, arguments: StoryArguments?) {
        let state = captionState
        let value = Self.captionValue(text: text, entities: entities, context: context, anchor: surfaceAnchor(), arguments: arguments)
        let shown = resolveFormattedDateEntities(text, entities: entities, normalize: { $0.sortedMarks }), content = LoomCaptionContent(value.captionSpans())
        let still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
        var emojis: [FrameSourceRegistration] = [], sources: [String: Value] = [:]
        for emoji in value.emojis where sources[String(emoji.fileId)] == nil {
            guard let frame = EmojiFrames.register(fileId: emoji.fileId, context: context) else { continue }
            emojis.append(frame.registration)
            sources[String(emoji.fileId)] = .string(frame.source(.loop, still: still) + ":rate=30:tint")
        }
        state.value = value
        state.emojis = emojis
        state.fields = [
            "on": .bool(true), "revealed": .bool(revealed), "animated": .bool(animated), "text": .string(shown.text),
            "entities": storyEntities(shown.text, shown.entities), "emoji": .record(LoomRecord(sources)),
            "size": .double(Double(darkAppearance.fontSize)), "spoken": .string(String.spokenLabel(content.spokenText)),
        ]
        state.interactions = LinkHooks.globalLinkExecutor()
        captionArguments = arguments
        view.nativeParagraphText = content.shaped
        applyCaptionContentFilter()
        layoutCaption()
    }

    func clearCaption() {
        let state = captionState
        guard state.value != nil else { return }
        state.value = nil
        state.fields = nil
        state.emojis = []
        view.nativeParagraphText = nil
        captionHover.move(target: nil, view: view, interactions: state.interactions, value: { _ in nil })
        layoutCaption()
    }

    static func captionValue(text: String, entities: [MessageTextEntity], context: any AccountContextProtocol, anchor: LoomPresentationHost?, arguments: StoryArguments?) -> ChatTextSpans {
        let color = darkAppearance.colors.text
        return ChatMessageEntities.caption(text, entities: entities, context: context, fontSize: darkAppearance.fontSize, look: darkAppearance,
            linkColor: color, code: color, pre: color, underlineLinks: true,
            openInfo: { [weak arguments, weak anchor] peerId, toChat, messageId, initialAction in
                if toChat {
                    arguments?.actions?.openChat(peerId, messageId, initialAction)
                } else {
                    arguments?.actions?.openPeerInfo(peerId, anchor)
                }
            },
            hashtag: { [weak actions = arguments?.actions] in actions?.hashtag($0) }
        )
    }

    func layoutCaption() {
        let state = captionState
        state.width = bounds.width
        var fields = state.fields ?? ["on": .bool(false), "animated": .bool(false)]
        fields["repost"] = state.repost?.record ?? .null
        handle("setCaption", [.record(fields), .double(bounds.width)])
    }

    private func applyCaptionContentFilter() {
        let view = self.view, filter = presentation.hostTextContentFilter
        guard view.theme.hostTextContentFilter?.id != filter?.id else { return }
        view.performPresentationUpdate { view.theme.hostTextContentFilter = filter }
    }

    func handleCaptionEvent(_ name: String, _ arguments: [Value]) -> Bool {
        let state = captionState
        switch name {
        case "captionLink":
            if let target = arguments.first?.asString { openCaptionLink(target) }
        case "captionCopyCode":
            if let code = arguments.first?.asString.flatMap(state.code) { Platform.current.pasteboard.copy(code) }
        default:
            return false
        }
        return true
    }

    private func openCaptionLink(_ target: String) {
        let state = captionState
        let event = currentEvent
        guard let link = state.link(target) else { return }
        if let date = link as? TextViewFormattedDateData {
            let items = date.contextMenuItems(remind: false)
            if !items.isEmpty, let event { LoomMenuHost.present(items, event: event, for: surfaceAnchor()) }
            return
        }
        if let event, event.kind == .mouseUp, let window = view.window,
           let hit = view.nativeParagraphLink(at: view.convert(event.locationInWindow, from: nil)), hit.target == target,
           hit.frame.width >= 1, hit.frame.height >= 1, let image = LoomModalMorph.controlImage(view, rect: hit.frame) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(hit.frame, to: nil)))
        }
        state.interactions.processURL(link)
    }

    func copyCaption(_ text: String) -> Bool {
        let value = captionState.value
        Self.copy(text, of: value, range: view.selectedTextRange.flatMap { value?.substring($0) == text ? $0 : nil })
        return true
    }

    private static func copy(_ text: String, of value: ChatTextSpans?, range: NSRange?) {
        if let range, let copy = value?.copy(range, trims: false, linkURL: { ($0 as? inAppLink)?.copied }) { copyToClipboard(copy.state) }
        else { Platform.current.pasteboard.copy(text) }
    }

    func showCaptionMenu(_ request: LoomTextMenu) {
        let interactions = captionState.interactions
        let target = request.linkValue is TextViewFormattedDateData ? nil : request.linkValue
        let resolved = target.flatMap { interactions.resolveLink($0) }
        let title = target.map { interactions.localizeLinkCopy(interactions.makeLinkType(($0, request.linkText ?? ""))) }
        let translation = resolved == nil ? (view.window as? HandlerWindow).flatMap { interactions.translate?(request.text, $0) } : nil
        let value = captionState.value
        let items = LoomMenuHost.copyItems(linkTitle: title, resolved: resolved != nil, translation: translation) {
            if let resolved { Platform.current.pasteboard.copy(resolved) } else if let range = request.selectionRange { Self.copy(request.text, of: value, range: range) }
        }
        guard let event = (request.event as LoomInputEvent).platformEvent else { return }
        LoomMenuHost.present(items, event: event, for: surfaceAnchor())
    }

    func setRepost(_ content: StoryChromeRepostContent?, arguments: StoryArguments?) {
        let state = captionState
        guard content != state.repostContent else { return }
        state.repostContent = content
        state.repost = content.map {
            StoryCaptionRepost(name: $0.name, channel: $0.channel, group: $0.group, placeholder: L.voiceOver.commonStory, loadsText: $0.storyId != nil && arguments != nil)
        }
        state.repostDisposable.set(nil)
        if let storyId = content?.storyId, let arguments {
            state.repostDisposable.set(((arguments.actions?.loadForward(storyId) ?? Promise(nil)).get() |> deliverOnMainQueue).start(next: { [weak self] item in
                guard let self else { return }
                self.captionState.repost?.load(item?.text)
                self.layoutCaption()
            }))
        }
        layoutCaption()
    }
}
