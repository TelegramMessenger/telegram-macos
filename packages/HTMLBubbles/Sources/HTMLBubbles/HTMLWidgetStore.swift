import ChatModeTypes
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import WidgetSandbox

public final class HTMLWidgetStore {
    private struct Key: Hashable {
        let mediaBox: ObjectIdentifier
        let messageId: MessageId
    }

    private struct Entry {
        var media: TelegramMediaWidget
        let state: HTMLBubbleState
    }

    public static let shared = HTMLWidgetStore()

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let capacity = 48

    public func state(mediaBox: MediaBox, message: Message, widget: TelegramMediaWidget, context: HTMLWidgetContext? = nil, document: TelegramMediaFile? = nil) -> HTMLBubbleState {
        return state(mediaBoxId: ObjectIdentifier(mediaBox), message: message, widget: widget, context: context) {
            document.map { Self.makeDocumentState($0, mediaBox: mediaBox, message: message) }
        }
    }

    private func reused(_ key: Key, widget: TelegramMediaWidget, context: HTMLWidgetContext?) -> HTMLBubbleState? {
        guard var entry = entries[key], entry.state.widgetContext == context, entry.media.width == widget.width, entry.media.height == widget.height, entry.media.payload == widget.payload, entry.media.isCopy == widget.isCopy, entry.media.canQuery == widget.canQuery, entry.media.backgroundQuery == widget.backgroundQuery, entry.media.widgetId == widget.widgetId else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        entry.media = widget
        entries[key] = entry
        return entry.state
    }

    func state(mediaBoxId: ObjectIdentifier, message: Message, widget: TelegramMediaWidget, context: HTMLWidgetContext?, make: () -> HTMLBubbleState? = { nil }) -> HTMLBubbleState {
        let key = Key(mediaBox: mediaBoxId, messageId: message.id)
        lock.lock()
        let current = reused(key, widget: widget, context: context)
        lock.unlock()
        if let current {
            current.updateWidgetData(Self.data(widget))
            return current
        }

        let state = make() ?? Self.makeState(widget: widget, outgoing: !message.flags.contains(.Incoming))
        if let context { state.attachWidget(context) }
        lock.lock()
        if let current = reused(key, widget: widget, context: context) {
            lock.unlock()
            current.updateWidgetData(Self.data(widget))
            return current
        }
        var removed = entries.updateValue(Entry(media: widget, state: state), forKey: key).map { [$0] } ?? []
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity {
            if let entry = entries.removeValue(forKey: order.removeFirst()) {
                removed.append(entry)
            }
        }
        lock.unlock()
        withExtendedLifetime(removed) {}
        return state
    }

    public func states(peerId: PeerId, id: Int32) -> [HTMLBubbleState] {
        lock.lock()
        defer { lock.unlock() }
        return order.reversed().filter { $0.messageId.peerId == peerId && $0.messageId.id == id }.compactMap { entries[$0]?.state }
    }

    public func allStates() -> [(messageId: MessageId, state: HTMLBubbleState)] {
        lock.lock()
        defer { lock.unlock() }
        return order.reversed().compactMap { key in entries[key].map { (key.messageId, $0.state) } }
    }

    private static let crashLock = NSLock()
    private static var crashes: [String: Int] = [:]
    static let crashLimit = 2

    static func recordCrash(_ key: String) -> Int {
        crashLock.lock()
        defer { crashLock.unlock() }
        let count = (crashes[key] ?? 0) + 1
        crashes[key] = count
        return count
    }

    static func resetCrashes(_ key: String) {
        crashLock.lock()
        crashes.removeValue(forKey: key)
        crashLock.unlock()
    }

    static func crashCount(_ key: String) -> Int {
        crashLock.lock()
        defer { crashLock.unlock() }
        return crashes[key] ?? 0
    }

    public static func preview(widget: TelegramMediaWidget, locale: String = "en-US") -> HTMLBubbleState {
        let state = makeState(widget: widget, outgoing: true)
        state.widgetPreview = true
        state.widgetPreviewLocale = HTMLWidgetContext.bcp47(locale)
        if widget.height == 0 {
            state.heightHint = 160
        }
        return state
    }

    private struct ProfileEntry {
        let widget: BotProfileWidget
        let context: HTMLWidgetContext
        let state: HTMLBubbleState
    }

    private var profileEntries: [String: ProfileEntry] = [:]
    private var profileOrder: [String] = []
    private let profileCapacity = 8

    public func profileState(widget: BotProfileWidget, context: HTMLWidgetContext, viewportHeight: CGFloat, safeArea: WidgetSafeArea, contentSafeArea: WidgetContentSafeArea) -> HTMLBubbleState {
        let key = "\(context.basePath)|\(context.botProfilePeerId?.toInt64() ?? 0)"
        lock.lock()
        if let entry = profileEntries[key], entry.context == context, entry.widget.payload == widget.payload, entry.widget.canQuery == widget.canQuery, entry.widget.backgroundQuery == widget.backgroundQuery {
            profileOrder.removeAll { $0 == key }
            profileOrder.append(key)
            profileEntries[key] = ProfileEntry(widget: widget, context: context, state: entry.state)
            lock.unlock()
            entry.state.updateWidgetData(Self.data(widget))
            return entry.state
        }
        lock.unlock()
        let state = Self.makeProfileState(widget: widget, context: context, viewportHeight: viewportHeight, safeArea: safeArea, contentSafeArea: contentSafeArea)
        lock.lock()
        var removed: [ProfileEntry] = []
        if let previous = profileEntries.updateValue(ProfileEntry(widget: widget, context: context, state: state), forKey: key) {
            removed.append(previous)
        }
        profileOrder.removeAll { $0 == key }
        profileOrder.append(key)
        while profileOrder.count > profileCapacity {
            if let entry = profileEntries.removeValue(forKey: profileOrder.removeFirst()) {
                removed.append(entry)
            }
        }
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

    private static func makeDocumentState(_ file: TelegramMediaFile, mediaBox: MediaBox, message: Message) -> HTMLBubbleState {
        let state = HTMLBubbleState(html: "", outgoing: false, engine: .twidget, selfContained: true)
        state.showsStats = false
        state.loadPage { complete in
            let reference = FileMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource)
            let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: .file, reference: reference).start()
            let html = mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1) |> map { data -> String? in
                guard let bytes = MediaBoxContent.read(path: data.storagePath, offset: 0, count: HTMLDocumentBubbles.maxSize + 1), bytes.count <= HTMLDocumentBubbles.maxSize else { return nil }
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
