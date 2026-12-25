import LoomSignalBridge
import PlatformServices
import FoundationUtils
import SwiftSignalKit
import TelegramCore
import Postbox
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import InlineStickerLayer
import InputView
import Foundation; import InputTextView
import ChatModeTypes
import ChatCore

struct StoryChromeRepostContent: Equatable {
    let name: String
    let channel: Bool
    let group: Bool
    let storyId: StoryId?

    init(_ info: EngineStoryItem.ForwardInfo) {
        switch info {
        case let .known(peer, id, _):
            let value = peer._asPeer()
            name = value.compactDisplayTitle
            channel = value.isChannel
            group = !value.isUser && !channel
            storyId = StoryId(peerId: peer.id, id: id)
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

final class StoryChromeCaptionState: LoomStoryCaptionState {
    var value: ChatTextSpans?
    var interactions = TextViewInteractions()
    var repostContent: StoryChromeRepostContent?
    let repostDisposable = MetaDisposable()

    deinit {
        repostDisposable.dispose()
    }
}

extension StoryChromeView {
    func setCaption(text: String, entities: [MessageTextEntity], revealed: Bool, animated: Bool, arguments: StoryArguments?) {
        let state = captionState
        let value = captionValue(text: text, entities: entities, arguments: arguments)
        let content = LoomCaptionContent(value.captionSpans())
        state.value = value
        state.show(content, revealed: revealed, animated: animated)
        state.interactions = LinkHooks.shared.globalLinkExecutor()
        captionArguments = arguments
        layoutCaption()
    }

    func clearCaption() {
        let state = captionState
        guard state.content != nil else { return }
        state.value = nil
        state.clear()
        layoutCaption()
    }

    private func captionValue(text: String, entities: [MessageTextEntity], arguments: StoryArguments?) -> ChatTextSpans {
        let anchor = surfaceAnchor()
        let color = darkAppearance.colors.text
        return ChatMessageEntities.caption(text, entities: entities, context: context, fontSize: darkAppearance.fontSize,
            textColor: color, linkColor: color, code: color, pre: color, underlineLinks: true, isDark: true,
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
        let fields: LoomRecord
        if let content = state.content {
            fields = captionFields(content, state: state)
        } else {
            fields = state.emptyFields
            captionText.removeAll()
            view.nativeParagraphText = nil
            captionHover.move(target: nil, view: view, interactions: state.interactions, value: { _ in nil })
            state.removeTargets()
        }
        handle("setCaption", [.record(fields), .double(bounds.width)])
    }

    private func captionFields(_ content: LoomCaptionContent, state: StoryChromeCaptionState) -> LoomRecord {
        let color = darkAppearance.colors.text
        let fold = LoomStoryCaptionFold(content, width: bounds.width, revealed: state.revealed) {
            LoomCaptionContent(LoomCaptionSpans(spans: [.init(L.storyItem.textShowMore, font: .bold(.text), color: color.cgColor)], formats: []))
        }
        var more: Value = .null
        if let line = fold.more {
            let layout = LoomCaptionSurface(content: line.content, shape: line.shape, presentation: LoomCaptionSurface.Presentation()).hosted
            more = fold.moreRecord(captionSpans("captionMore", text: line.content.text, layout: layout))
        } else {
            captionText.unregister("captionMore")
        }
        state.settle(fold.shape)
        let surface = LoomCaptionSurface(content: content, shape: fold.shape, presentation: state.paint)
        let layout = state.layout(content, shape: fold.shape, surface: surface, tint: color.cgColor, spoilerColor: color.withAlphaComponent(1).cgColor,
                                  snap: { $0.toScreenPixel }, isEmoji: { ($0 as? InlineStickerItem)?.customEmojiAttribute != nil })
        view.nativeParagraphText = content.shaped
        applyCaptionContentFilter()
        return state.fields(fold, text: captionSpans("caption", text: content.text, layout: layout), more: more, spoken: String.spokenLabel(content.spokenText))
    }

    private func captionSpans(_ id: String, text: String, layout: LoomHostTextLayout?) -> Value {
        guard let layout else {
            captionText.unregister(id)
            return .list([])
        }
        return .list([LoomHostText.span(id: id, generation: captionText.register(id, layout.withPaletteIdentity(view.theme.identity)), text: text)])
    }

    private func applyCaptionContentFilter() {
        let filter = presentation.contentFilter
        let hostFilter: LoomHostTextContentFilter? = filter.isIdentity ? nil : .init(id: filter, applyBGRA: filter.applyBGRA)
        var theme = view.theme
        guard theme.hostTextContentFilter?.id != hostFilter?.id else { return }
        theme.hostTextContentFilter = hostFilter
        let view = self.view
        view.performPresentationUpdate { view.theme = theme }
    }

    func handleCaptionEvent(_ name: String, _ arguments: [Value]) -> Bool {
        let state = captionState
        switch name {
        case "captionLink":
            if let target = arguments.first?.asString { openCaptionLink(target) }
        case "captionCopyCode":
            if let code = arguments.first?.asInt.flatMap(state.codeText) { state.interactions.copyToClipboard?(code) }
        default:
            return false
        }
        return true
    }

    private func openCaptionLink(_ target: String) {
        let state = captionState
        let event = currentEvent
        let link: LoomCaptionContent.Link
        switch state.target(target) {
        case let .date(date):
            let items = date.contextMenuItems()
            if !items.isEmpty, let event { LoomMenuHost.present(items, event: event, for: surfaceAnchor()) }
            return
        case let .link(value): link = value
        case nil: return
        }
        if let event, event.kind == .mouseUp, let window = view.window,
           let hit = view.nativeParagraphLink(at: view.convert(event.locationInWindow, from: nil)), hit.target == target,
           hit.frame.width >= 1, hit.frame.height >= 1, let image = LoomModalMorph.controlImage(view, rect: hit.frame) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(hit.frame, to: nil)))
        }
        state.interactions.processURL(link.value)
    }

    func captionLinkValue(_ target: String) -> Any? {
        captionState.links[target]?.value
    }

    func captionEmoji(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        guard let item = captionState.emojis[id] as? InlineStickerItem else { return nil }
        return LoomAnimatedEmoji.make(item, size: size, tint: tint, context: context)
    }

    func copyCaption(_ text: String) -> Bool {
        let state = captionState
        if state.interactions.copy?() == true { return true }
        if let value = state.value, let range = view.selectedTextRange, value.substring(range) == text,
           let copy = value.copy(range, trims: false, linkURL: LinkHooks.shared.copiedLinkURL) {
            copyToClipboard(copy.state)
        } else {
            Platform.current.pasteboard.copy(text)
        }
        return true
    }

    func showCaptionMenu(_ request: LoomTextMenu) {
        let interactions = captionState.interactions
        let target = request.linkValue is TextViewFormattedDateData ? nil : request.linkValue
        let resolved = target.flatMap { interactions.resolveLink($0) }
        let title = target.map { interactions.localizeLinkCopy(interactions.makeLinkType(($0, request.linkText ?? ""))) }
        let translation = resolved == nil ? (view.window as? HandlerWindow).flatMap { interactions.translate?(request.text, $0) } : nil
        let value = captionState.value
        let items = LoomMenuHost.copyItems(linkTitle: title, resolved: resolved != nil, translation: translation) {
            if let resolved {
                Platform.current.pasteboard.copy(resolved)
            } else if let range = request.selectionRange, interactions.copy?() != true {
                if let copy = value?.copy(range, trims: false, linkURL: LinkHooks.shared.copiedLinkURL) {
                    copyToClipboard(copy.state)
                } else {
                    Platform.current.pasteboard.copy(request.text)
                }
            }
        }
        guard let event = (request.event as LoomInputEvent).platformEvent else { return }
        LoomMenuHost.present(items, event: event, for: surfaceAnchor())
    }

    func setRepost(_ content: StoryChromeRepostContent?, arguments: StoryArguments?) {
        let state = captionState
        guard content != state.repostContent else { return }
        state.repostContent = content
        state.repost = content.map {
            LoomStoryCaptionRepost(name: $0.name, channel: $0.channel, group: $0.group, placeholder: L.voiceOver.commonStory, loadsText: $0.storyId != nil && arguments != nil)
        }
        state.repostDisposable.set(nil)
        guard let content else {
            layoutCaption()
            return
        }
        if let storyId = content.storyId, let arguments {
            state.repostDisposable.set(((arguments.actions?.loadForward(storyId) ?? Promise(nil)).get() |> deliverOnMainQueue).start(next: { [weak self] item in
                guard let self else { return }
                self.captionState.repost?.load(item?.text)
                self.layoutCaption()
            }))
        }
        layoutCaption()
    }
}
