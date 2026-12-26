import Foundation
import HTMLBubbles
import ChatModeTypes
import LocalAgent
import Localization
import TelegramTheme

final class AIAssistantWidgetPreparation {
    enum Result {
        case legacy
        case pending
        case ready(ChatAssistantWidgetAttribute)
        case failed

        var bitmapBytes: Int {
            if case let .ready(attribute) = self, case let .html(image, _)? = attribute.content {
                return image.bytesPerRow * image.height
            }
            return 0
        }
    }

    private struct Entry {
        let generation: UUID
        let hash: Int
        var result: Result
        var previous: ChatAssistantWidgetAttribute?

        var bitmapBytes: Int {
            result.bitmapBytes + (previous.map { Result.ready($0).bitmapBytes } ?? 0)
        }

        var visibleResult: Result {
            if case .pending = result, let previous { return .ready(previous) }
            return result
        }
    }

    private static let queue = DispatchQueue(label: "AIAssistant.widgetPreparation", qos: .userInitiated)
    private var entries: [Int32: Entry] = [:]
    private var bitmapBytes = 0
    private let maxBitmapBytes = 24 << 20

    var ids: [Int32] { Array(entries.keys) }

    func remove(_ id: Int32) {
        if let removed = entries.removeValue(forKey: id) {
            bitmapBytes -= removed.bitmapBytes
        }
    }

    func result(_ record: AIAssistantRecord, history: AIAssistantHistory, updated: @escaping (Int32) -> Void) -> Result {
        guard let widget = record.widget, widget.loom == nil, record.service != true else { return .legacy }
        let kind = widget.isWeb ? nil : AIAssistantBuiltInCard.kind(widget.html)
        if kind == nil, !widget.isWeb, AIAssistantActivityWidget.isActivity(widget.html) || AIAssistantCompactWidget.isCompact(widget.html) {
            return .legacy
        }
        if kind == nil, AIAssistantLockdown.isOn {
            remove(record.id)
            return .failed
        }

        let id = record.id
        var hasher = Hasher()
        hasher.combine(widget.html)
        hasher.combine(widget.web)
        hasher.combine(widget.pendingWeb)
        hasher.combine(widget.data)
        hasher.combine(widget.width)
        hasher.combine(widget.height)
        let hash = hasher.finalize()
        let existing = entries[id]
        if let existing, existing.hash == hash {
            return existing.visibleResult
        }
        var previous: ChatAssistantWidgetAttribute?
        if case let .ready(attribute)? = existing?.visibleResult {
            switch attribute.content {
            case let .card(card)? where card.kind == kind: previous = attribute
            case .html? where kind == nil: previous = attribute
            default: break
            }
        }
        let generation = UUID()
        remove(id)
        let pending = Entry(generation: generation, hash: hash, result: .pending, previous: previous)
        entries[id] = pending
        bitmapBytes += pending.bitmapBytes

        let complete: (ChatAssistantWidgetAttribute.Content?) -> Void = { [weak self] content in
            guard let self, let entry = self.entries[id], entry.generation == generation else { return }
            self.bitmapBytes -= entry.bitmapBytes
            var result: Result = content.map { .ready(ChatAssistantWidgetAttribute($0)) } ?? .failed
            if result.bitmapBytes > self.maxBitmapBytes - self.bitmapBytes {
                result = .failed
            }
            #if DEBUG
            if case .failed = result {
                NSLog("AIAssistant: widget \(id) could not be prepared")
            }
            #endif
            self.entries[id]?.result = result
            self.entries[id]?.previous = nil
            self.bitmapBytes += result.bitmapBytes
            updated(id)
        }

        if let kind {
            Self.queue.async {
                let card = widget.data.flatMap { AIAssistantBuiltInCard.prepare(kind, json: $0) }
                DispatchQueue.main.async { complete(card.map { .card($0) }) }
            }
        } else {
            let presentation = theme
            let locale = appCurrentLanguage.languageCode
            let render: (String?) -> Void = { html in
                guard let html else { return complete(nil) }
                HTMLWidgetSnapshot.render(html: html, data: widget.data, width: widget.width, height: widget.height, presentation: presentation, locale: locale) { image, size in
                    complete(image.map { .html($0, size) })
                }
            }
            if widget.isWeb {
                Self.queue.async {
                    let html = widget.pendingWeb ?? history.webPage(widget)
                    DispatchQueue.main.async { render(html) }
                }
            } else {
                render(widget.html)
            }
        }
        return pending.visibleResult
    }
}
