import LoomAppKit; import FoundationUtils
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
import InputTextView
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

    deinit {
        timer?.invalidate()
        request.dispose()
    }

    func move(target: String?, view: LoomView, interactions: TextViewInteractions, value: @escaping (String) -> Any?) {
        if let target, let link = value(target) {
            interactions.hoverOnLink(.entered(link))
        } else {
            interactions.hoverOnLink(.exited)
        }
        guard target != self.target else { return }
        timer?.invalidate()
        timer = nil
        request.set(nil)
        self.target = target
        guard let target, interactions.longHoverOnLink != nil else { return }
        let timer = SwiftSignalKit.Timer(timeout: 1, repeat: false, completion: { [weak self, weak view] timer in
            guard let self, let view, self.timer === timer, self.target == target, let link = value(target) else { return }
            self.timer = nil
            guard !LoomMenuPresenter.isShown else { return }
            request.set(interactions.longHoverOnLink?(link, view))
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }
}

final class StoryChromeCaptionState {
    var value: ChatTextSpans?
    var content: LoomCaptionContent?
    var paint = LoomCaptionSurface.Presentation()
    var revealed = false
    var animated = false
    var serial = 0
    var appear = false
    var lineCount = -1
    var width: CGFloat = -1
    var links: [String: LoomCaptionContent.Link] = [:]
    var headers: [NSRange] = []
    var emojis: [String: InlineStickerItem] = [:]
    var interactions = TextViewInteractions()
    var repost: StoryChromeRepostContent?
    var repostText = ""
    var repostTextVisible = false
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
        if state.content?.isEqual(to: content) != true {
            state.content = content
            state.paint = LoomCaptionSurface.Presentation()
            state.lineCount = -1
        }
        state.revealed = revealed
        state.animated = animated
        state.interactions = LinkHooks.shared.globalLinkExecutor()
        captionArguments = arguments
        layoutCaption()
    }

    func clearCaption() {
        let state = captionState
        guard state.content != nil else { return }
        state.value = nil
        state.content = nil
        state.lineCount = -1
        state.animated = false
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
        var fields: LoomRecord = ["on": .bool(false), "animated": .bool(state.animated), "repost": repostRecord()]
        if let content = state.content {
            fields = captionFields(content, state: state)
            fields["repost"] = repostRecord()
        } else {
            captionText.removeAll()
            view.nativeParagraphText = nil
            captionHover.move(target: nil, view: view, interactions: state.interactions, value: { _ in nil })
            state.links = [:]
            state.headers = []
            state.emojis = [:]
        }
        handle("setCaption", [.record(fields), .double(bounds.width)])
    }

    private func captionFields(_ content: LoomCaptionContent, state: StoryChromeCaptionState) -> LoomRecord {
        let width = bounds.width - 20
        let lineLimit = state.revealed ? nil : 2
        var shape = content.measure(width: width, lineLimit: lineLimit)
        let overflows = shape.truncated
        var more: Value = .null
        if overflows, !state.revealed {
            let moreContent = LoomCaptionContent(LoomCaptionSpans(spans: [.init(L.storyItem.textShowMore, font: .bold(.text), color: darkAppearance.colors.text)], formats: []))
            let moreShape = moreContent.measure(width: .greatestFiniteMagnitude, lineLimit: nil)
            shape = content.measure(width: width, lineLimit: lineLimit, reserve: moreShape.size.width)
            let moreLayout = LoomCaptionSurface(content: moreContent, shape: moreShape, presentation: LoomCaptionSurface.Presentation()).hosted
            more = .record(["text": captionSpans("captionMore", text: moreContent.text, layout: moreLayout),
                            "w": .double(Double(moreShape.size.width)), "h": .double(Double(moreShape.size.height))])
        } else {
            captionText.unregister("captionMore")
        }
        if shape.lines.count != state.lineCount {
            state.lineCount = shape.lines.count
            state.serial += 1
            state.appear = state.animated
        }
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: state.paint)
        let layout = captionLayout(content, shape: shape, surface: surface, state: state)
        view.nativeParagraphText = content.shaped
        applyCaptionContentFilter()
        let headers: [Value] = surface.codeHeaders.enumerated().map { index, header in
            .record(["index": .int(index), "x": .double(Double(header.rect.minX)), "y": .double(Double(header.rect.minY)),
                     "w": .double(Double(header.rect.width)), "h": .double(Double(header.rect.height))])
        }
        state.headers = surface.codeHeaders.map(\.firstLine)
        return [
            "on": .bool(true), "revealed": .bool(state.revealed), "animated": .bool(state.animated),
            "overflows": .bool(overflows), "serial": .int(state.serial), "appear": .bool(state.appear),
            "textW": .double(Double(shape.size.width)), "textH": .double(Double(shape.size.height)),
            "text": captionSpans("caption", text: content.text, layout: layout), "more": more, "headers": .list(headers),
            "spoken": .string(String.spokenLabel(content.spokenText)),
        ]
    }

    private func captionLayout(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, surface: LoomCaptionSurface, state: StoryChromeCaptionState) -> LoomHostTextLayout? {
        var links: [String: LoomCaptionContent.Link] = [:]
        for (index, link) in content.links.enumerated() {
            links[String(index)] = link
        }
        state.links = links
        state.emojis = [:]
        guard let hosted = surface.hosted, content.shaped.length > 0 else { return nil }
        var placed: [(range: NSRange, id: String, rect: CGRect)] = []
        for mark in content.marks {
            guard let item = mark.value as? InlineStickerItem, item.customEmojiAttribute != nil,
                  let rect = hosted.embeddedRect(for: mark.range)?.toScreenPixel, rect.width > 10 else { continue }
            let id = "storyCaption.emoji.\(state.serial).\(placed.count)"
            state.emojis[id] = item
            placed.append((mark.range, id, rect))
        }
        let spoilers: [(range: NSRange, rect: CGRect)]
        if state.paint.spoilersVisible {
            spoilers = []
        } else {
            let ranges = shape.lines.flatMap { line in content.spoilers.compactMap { $0.intersection(line.range) } }
            spoilers = Array(zip(ranges, surface.spoilerRects)).map { (range: $0.0, rect: $0.1) }
        }
        let paint = state.paint
        return LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true, links: content.hitLinks, fills: hosted.fills,
                                  spoilers: spoilers, spoilerColor: darkAppearance.colors.text.withAlphaComponent(1).cgColor, emojis: placed,
                                  decoration: hosted.decoration, inlineMediaTint: darkAppearance.colors.text.cgColor,
                                  onSpoilerReveal: { paint.spoilersVisible = true })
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
            if let index = arguments.first?.asInt, state.headers.indices.contains(index), let content = state.content {
                state.interactions.copyToClipboard?(content.codeText(from: state.headers[index]))
            }
        default:
            return false
        }
        return true
    }

    private func openCaptionLink(_ target: String) {
        let state = captionState
        let event = currentEvent
        if let date = state.links[target]?.value as? TextViewFormattedDateData {
            let items = date.contextMenuItems()
            if !items.isEmpty, let event { LoomMenuHost.present(items, event: event, for: surfaceAnchor()) }
            return
        }
        guard let link = state.links[target] else { return }
        if let event, event.type == .leftMouseUp, let window = view.window,
           let hit = view.nativeParagraphLink(at: view.convert(event.locationInWindow, from: nil)), hit.target == target,
           hit.frame.width >= 1, hit.frame.height >= 1, let image = LoomModalMorph.controlImage(view, rect: hit.frame) {
            LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(hit.frame, to: nil)))
        }
        state.interactions.processURL(link.value)
    }

    func captionLinkValue(_ target: String) -> Any? {
        captionState.links[target]?.value
    }

    func captionEmoji(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard let item = captionState.emojis[id] else { return nil }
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
        let translation = resolved == nil ? (view.window as? Window).flatMap { interactions.translate?(request.text, $0) } : nil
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
        LoomMenuHost.present(items, event: request.event, for: surfaceAnchor())
    }

    func setRepost(_ content: StoryChromeRepostContent?, arguments: StoryArguments?) {
        let state = captionState
        guard content != state.repost else { return }
        state.repost = content
        state.repostDisposable.set(nil)
        guard let content else {
            layoutCaption()
            return
        }
        state.repostText = L.voiceOver.commonStory
        if let storyId = content.storyId, let arguments {
            state.repostTextVisible = true
            state.repostDisposable.set(((arguments.actions?.loadForward(storyId) ?? Promise(nil)).get() |> deliverOnMainQueue).start(next: { [weak self] item in
                guard let self else { return }
                let state = self.captionState
                if let item {
                    state.repostText = item.text
                }
                state.repostTextVisible = !(item?.text.isEmpty == true || item == nil)
                self.layoutCaption()
            }))
        } else {
            state.repostTextVisible = false
        }
        layoutCaption()
    }

    private func repostRecord() -> Value {
        let state = captionState
        guard let content = state.repost else { return .null }
        return .record([
            "name": .string(content.name),
            "channel": .bool(content.channel),
            "group": .bool(content.group),
            "text": .string(state.repostText),
            "textVisible": .bool(state.repostTextVisible)
        ])
    }
}
