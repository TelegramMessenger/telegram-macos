import ChatHistoryModel
import ChatModeTypes
import ChatUI
import Foundation
import InputDataUI
import LoomUI
import NewsUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

extension AppHooks {
    static func installNews() {
        AppActions.register(.newsMakePostContent) { newsPostContent($1.0, column: $1.1, fontSize: $1.2, context: $0, report: $1.3, openPeer: $1.4) }
        AppActions.register(.newsDrawnImageSource) { _, _ in ChatMessagePreview.drawnImageSource }
    }
}

#if DEBUG
private let newsTracesChatBubbles = ProcessInfo.processInfo.environment["TG_NEWS_TRACE_FILE"]?.isEmpty == false
#endif

private final class NewsChannelInteractions {
    private struct Key: Hashable {
        let account: EnginePeer.Id
        let peer: EnginePeer.Id
    }

    private struct Entry {
        weak var interaction: ChatInteraction?
        let peer: EngineRawPeer?
    }

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let limit = 64

    func interaction(for message: EngineRawMessage, context: any AccountContextProtocol) -> ChatInteraction {
        let key = Key(account: context.peerId, peer: message.id.peerId)
        let peer = message.peers[message.id.peerId]
        lock.lock()
        let cached = entries[key]
        lock.unlock()
        if let cached, let interaction = cached.interaction, samePeer(cached.peer, peer) { return interaction }
        let interaction = newsPostInteraction(message, context: context)
        lock.lock()
        entries[key] = Entry(interaction: interaction, peer: peer)
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > limit { entries[order.removeFirst()] = nil }
        lock.unlock()
        return interaction
    }

    private func samePeer(_ lhs: EngineRawPeer?, _ rhs: EngineRawPeer?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.isEqual(rhs)
    }
}

private let newsChannelInteractions = NewsChannelInteractions()

private func newsPostInteraction(_ message: EngineRawMessage, context: any AccountContextProtocol) -> ChatInteraction {
    let interaction = ChatInteraction(chatLocation: .peer(message.id.peerId), context: context, isLogInteraction: true, disableSelectAbility: true)
    interaction.update(animated: false) { $0.updatingHeader { ($0.peer, $0.mainPeer) = (message.peers[message.id.peerId], message.peers[message.id.peerId]) } }
    interaction.vote = { id, options, _ in context.sayIfRefused(context.engine.messages.requestMessageSelectPollOption(messageId: id, opaqueIdentifiers: options)) }
    return interaction
}

private let newsPresentations = Atomic<[CGFloat: (theme: TelegramPresentationTheme, presentation: TelegramPresentationTheme)]>(value: [:])

private func newsPresentation(fontSize: CGFloat) -> TelegramPresentationTheme {
    let current = theme
    if let cached = newsPresentations.with({ $0[fontSize] }), cached.theme === current { return cached.presentation }
    let made = TelegramPresentationTheme(colors: current.colors, cloudTheme: current.cloudTheme, search: current.search, chatList: current.chatList, tabBar: current.tabBar, icons: current.icons, bubbled: false, fontSize: fontSize, wallpaper: current.wallpaper, emoticonThemes: current.emoticonThemes, backgroundSize: current.backgroundSize)
    _ = newsPresentations.modify { value in
        var value = value.filter { $0.value.theme === current }
        value[fontSize] = (current, made)
        return value
    }
    return made
}

private func newsPostContent(_ message: EngineRawMessage, column: CGFloat, fontSize: CGFloat, context: any AccountContextProtocol,
                             report: @escaping (EngineMessage.Id, EngineFeedAction) -> Void, openPeer: @escaping (EnginePeer.Id, EngineMessage.Id?) -> Void) -> NewsNativePostContent? {
    guard !message.text.isEmpty || !message.media.isEmpty || message.attributes.contains(where: { $0 is RichTextMessageAttribute }) else { return nil }
    let presentationStarted = ProcessInfo.processInfo.systemUptime
    let presentation = newsPresentation(fontSize: fontSize)
    let interactionStarted = ProcessInfo.processInfo.systemUptime
    let interaction = newsChannelInteractions.interaction(for: message, context: context)
    let bind: () -> Void = {
        interaction.reportFeedEvent = report
        interaction.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
    }
    let key = "\(message.id)_\(message.stableVersion)_\(message.text.hashValue)_\(message.media.map { $0.id })_\(column)_\(presentation.fontSize)_\(ObjectIdentifier(theme))_\(appAppearance.language.languageCode)"
    let contentStarted = ProcessInfo.processInfo.systemUptime
    func appendTrace(_ timings: inout String) {
        #if DEBUG
        if newsTracesChatBubbles {
            let bubble = ChatMessagePreview.chatBubblePrepareCost(for: message, width: column + 120, interaction: interaction, presentation: presentation)
            timings += bubble.map { String(format: " chat %.2f", $0) } ?? " chat -"
        }
        #endif
    }
    if message.media.isEmpty, let body = ChatMessagePreview.makeNewsBody(for: message, column: column, interaction: interaction, presentation: presentation) {
        let bodyEnded = ProcessInfo.processInfo.systemUptime
        var drawn = NewsNativePostContent(key: key, size: body.size, textOrigin: body.textOrigin, collapsedHeight: body.collapsedHeight, shortCollapsedHeight: body.shortCollapsedHeight, shortCollapsedLineEnd: body.shortCollapsedLineEnd)
        drawn.drawn = NewsDrawnPostBody(text: body.text, linkInfo: body.linkInfo, openLink: { bind(); return body.openLink($0) })
        drawn.timings = String(format: "theme %.2f interaction %.2f content %.2f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (bodyEnded - contentStarted) * 1000) + body.sections
        appendTrace(&drawn.timings)
        return drawn
    }
    if message.text.isEmpty, !message.media.isEmpty, let preview = ChatMessagePreview.makeNewsPreview(for: message, column: column, interaction: interaction, presentation: presentation) {
        let previewEnded = ProcessInfo.processInfo.systemUptime
        var drawn = NewsNativePostContent(key: key, size: preview.size, textOrigin: preview.origin, collapsedHeight: nil)
        drawn.drawnPreview = NewsDrawnPostPreview(origin: preview.origin, parts: preview.parts, under: preview.under, over: preview.over, anchors: preview.anchors, openLink: { bind(); return preview.openLink($0) }, open: { bind(); return preview.open($0) })
        drawn.timings = String(format: "theme %.2f interaction %.2f content %.2f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (previewEnded - contentStarted) * 1000) + preview.sections
        appendTrace(&drawn.timings)
        return drawn
    }
    let native = newsPostInteraction(message, context: context)
    native.reportFeedEvent = report
    native.openInfo = { peerId, _, target, _ in openPeer(peerId, target) }
    guard let content = ChatMessagePreview.makeNewsContent(for: message, column: column, interaction: native, presentation: presentation) else { return nil }
    let contentEnded = ProcessInfo.processInfo.systemUptime
    var result = NewsNativePostContent(key: key, size: content.size, textOrigin: content.textOrigin, collapsedHeight: content.collapsedHeight, shortCollapsedHeight: content.shortCollapsedHeight, shortCollapsedLineEnd: content.shortCollapsedLineEnd, makeView: content.makeView)
    result.openLink = ChatMessagePreview.openNativeLink
    result.claimOwner = content.claimOwner
    result.timings = String(format: "theme %.1f interaction %.1f content %.1f ", (interactionStarted - presentationStarted) * 1000, (contentStarted - interactionStarted) * 1000, (contentEnded - contentStarted) * 1000) + content.sections
    return result
}
