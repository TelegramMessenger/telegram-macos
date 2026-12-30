import ChatModeTypes
import Foundation
import HTMLBubblePolicy
import SwiftSignalKit
import TelegramCore
import WidgetSandbox

public final class HTMLWidgetStore {
    private struct Key: Hashable {
        let mediaBox: ObjectIdentifier
        let messageId: EngineMessage.Id
    }

    public static let shared = HTMLWidgetStore()

    private let lock = NSLock()
    private var messages = HTMLWidgetCache<Key, HTMLWidgetIdentity<HTMLWidgetContext>, HTMLBubbleState>(capacity: 48)

    public func state(engine: TelegramEngine, message: EngineRawMessage, widget: TelegramMediaWidget, context: HTMLWidgetContext? = nil, document: TelegramMediaFile? = nil) -> HTMLBubbleState {
        return state(mediaBoxId: ObjectIdentifier(engine.account), message: message, widget: widget, context: context) {
            document.map { Self.makeDocumentState($0, engine: engine, message: message) }
        }
    }

    func state(mediaBoxId: ObjectIdentifier, message: EngineRawMessage, widget: TelegramMediaWidget, context: HTMLWidgetContext?, make: () -> HTMLBubbleState? = { nil }) -> HTMLBubbleState {
        let key = Key(mediaBox: mediaBoxId, messageId: message.id)
        let identity = HTMLWidgetIdentity(context: context, width: widget.width, height: widget.height, payload: widget.payload, isCopy: widget.isCopy, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, widgetId: widget.widgetId)
        lock.lock()
        let kept = messages.use(key, identity)
        lock.unlock()
        if let kept {
            kept.updateWidgetData(Self.data(widget))
            return kept
        }

        let state = make() ?? Self.makeState(widget: widget, outgoing: !message.flags.contains(.Incoming))
        if let context { state.attachWidget(context) }
        lock.lock()
        if let kept = messages.use(key, identity) {
            lock.unlock()
            kept.updateWidgetData(Self.data(widget))
            return kept
        }
        let removed = messages.insert(state, key, identity)
        lock.unlock()
        withExtendedLifetime(removed) {}
        return state
    }

    public func states(peerId: EnginePeer.Id, id: Int32) -> [HTMLBubbleState] {
        lock.lock()
        defer { lock.unlock() }
        return messages.newestFirst.filter { $0.key.messageId.peerId == peerId && $0.key.messageId.id == id }.map { $0.state }
    }

    public func allStates() -> [(messageId: EngineMessage.Id, state: HTMLBubbleState)] {
        lock.lock()
        defer { lock.unlock() }
        return messages.newestFirst.map { ($0.key.messageId, $0.state) }
    }

    static let crashes = HTMLWidgetCrashes()

    public static func preview(widget: TelegramMediaWidget, locale: String = "en-US") -> HTMLBubbleState {
        let state = makeState(widget: widget, outgoing: true)
        state.widgetPreview = true
        state.widgetPreviewLocale = HTMLWidgetContext.bcp47(locale)
        if widget.height == 0 {
            state.heightHint = 160
        }
        return state
    }

    private var profiles = HTMLWidgetCache<String, HTMLWidgetIdentity<HTMLWidgetContext>, HTMLBubbleState>(capacity: 8)

    public func profileState(widget: BotProfileWidget, context: HTMLWidgetContext, viewportHeight: CGFloat, safeArea: WidgetSafeArea, contentSafeArea: WidgetContentSafeArea) -> HTMLBubbleState {
        let key = "\(context.basePath)|\(context.botProfilePeerId?.toInt64() ?? 0)"
        let identity = HTMLWidgetIdentity(context: context, payload: widget.payload, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery)
        lock.lock()
        let kept = profiles.use(key, identity)
        lock.unlock()
        if let kept {
            kept.updateWidgetData(Self.data(widget))
            return kept
        }
        let state = Self.makeProfileState(widget: widget, context: context, viewportHeight: viewportHeight, safeArea: safeArea, contentSafeArea: contentSafeArea)
        lock.lock()
        let removed = profiles.insert(state, key, identity)
        lock.unlock()
        withExtendedLifetime(removed) {}
        return state
    }

    static func makeProfileState(widget: BotProfileWidget, context: HTMLWidgetContext, viewportHeight: CGFloat, safeArea: WidgetSafeArea, contentSafeArea: WidgetContentSafeArea) -> HTMLBubbleState {
        let media = TelegramMediaWidget(width: 0, height: 0, payload: widget.payload, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, chatData: widget.chatData, publicData: widget.publicData, publicDataHash: widget.publicDataHash)
        let state = makeState(widget: media, outgoing: false)
        state.isProfilePage = true
        state.maximumWidgetHeight = CGFloat(WidgetSurface.pageMaximumHeight)
        state.attachWidget(context)
        state.configureProfilePage(viewportHeight: viewportHeight, safeArea: safeArea, contentSafeArea: contentSafeArea)
        return state
    }

    public static func data(_ widget: BotProfileWidget) -> WidgetData {
        return WidgetData(chatData: widget.chatData.flatMap { String(data: $0, encoding: .utf8) }, publicData: widget.publicData.flatMap { String(data: $0, encoding: .utf8) })
    }

    static func data(_ widget: TelegramMediaWidget) -> WidgetData {
        return WidgetData(chatData: widget.isCopy ? nil : widget.chatData.flatMap { String(data: $0, encoding: .utf8) }, publicData: widget.publicData.flatMap { String(data: $0, encoding: .utf8) })
    }

    private static func makeDocumentState(_ file: TelegramMediaFile, engine: TelegramEngine, message: EngineRawMessage) -> HTMLBubbleState {
        let state = HTMLBubbleState(html: "", outgoing: false, engine: .twidget, selfContained: true)
        state.showsStats = false
        state.loadPage { complete in
            let reference = FileMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource)
            let fetch = engine.resources.fetch(reference: reference, userLocation: .peer(message.id.peerId), userContentType: .file).start()
            let html = engine.resources.data(resource: EngineMediaResource(file.resource)) |> filter { $0.isComplete } |> take(1) |> map { data -> String? in
                guard let bytes = EngineMediaBoxContent.read(path: data.storagePath, offset: 0, count: HTMLDocumentBubbles.maxSize + 1), bytes.count <= HTMLDocumentBubbles.maxSize else { return nil }
                return String(data: bytes, encoding: .utf8)
            } |> timeout(30, queue: .concurrentDefaultQueue(), alternate: .single(nil))
            _ = html.start(next: complete, completed: { fetch.dispose() })
        }
        return state
    }

    static func makeState(widget: TelegramMediaWidget, outgoing: Bool) -> HTMLBubbleState {
        let state: HTMLBubbleState
        if widget.width >= 0, widget.height >= 0, !widget.payload.isEmpty, widget.payload.count <= HTMLWidgetPayload.maximumHTMLSize {
            state = HTMLBubbleState(html: "", outgoing: outgoing, engine: .twidget, selfContained: true)
            if widget.height > 0 {
                state.requestedHeight = CGFloat(widget.height)
                state.heightHint = HTMLWidgetSize.clampedHeight(CGFloat(widget.height))
                state.fixedHeight = state.heightHint
            }
            state.isWidgetMessage = true
            state.loadPage { HTMLWidgetPayload.decode(widget.payload, completion: $0) }
        } else {
            state = HTMLBubbleState(html: "<p>\(L.htmlWidget.storeWidgetUnavailable)</p>", outgoing: outgoing, engine: .twidget, selfContained: true)
            state.isWidgetMessage = true
        }
        state.updateWidgetData(data(widget))
        state.showsStats = false
        return state
    }
}
