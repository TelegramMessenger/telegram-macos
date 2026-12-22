import Foundation
import LoomAppKit
import ChatHistoryModel
import LoomCore
import LoomUI

final class ChatInputAccessoryHostText {
    struct Measurement: Equatable {
        let string: String
        let line: TextLine?
        let size: CGSize
        let constrainedWidth: CGFloat

        init(_ text: ChatAccessoryHistoryText) {
            string = text.layout.label.string
            line = text.layout.lines.first?.line
            size = text.layout.size
            constrainedWidth = text.constrainedWidth
        }

        static func == (lhs: Measurement, rhs: Measurement) -> Bool {
            lhs.string == rhs.string && lhs.line === rhs.line && lhs.size == rhs.size && lhs.constrainedWidth == rhs.constrainedWidth
        }
    }

    private let registry = LoomHostText.shared
    private let scope = "chatAccessory.\(UUID().uuidString)"
    private var displayed: [String: UInt64] = [:]
    private var staged: [String: UInt64] = [:]
    private var revision = 0

    var isCurrent: Bool { displayed.allSatisfy { registry.entry($0.key)?.generation == $0.value } }

    func begin() {
        discard()
        revision += 1
    }

    func publish() {
        for id in displayed.keys { registry.unregister(id) }
        displayed = staged
        staged.removeAll(keepingCapacity: true)
    }

    func discard() {
        for id in staged.keys { registry.unregister(id) }
        staged.removeAll(keepingCapacity: true)
    }

    deinit {
        discard()
        for id in displayed.keys { registry.unregister(id) }
    }

    func spans(_ records: Value, field: String, text source: ChatAccessoryHistoryText, width: CGFloat, palette: Int) -> Value {
        let layout = source.layout
        guard case let .list(spans) = records, spans.count == 1, case var .record(style) = spans[0],
              let text = style["text"]?.asString, !text.isEmpty, style["emoji"] == nil, style["embedded"] == nil,
              style["spoiler"] == nil, style["strike"] == nil, style["underline"] == nil,
              layout.lines.count == 1, let line = layout.lines.first,
              layout.quotes.isEmpty, layout.embeddedItems.isEmpty,
              line.frame.width > 0, layout.size.height > 0, width.isFinite, ceil(line.frame.width) - width <= 0.5,
              let prepared = LoomHostTextLayout(lines: [line.line], origins: [CGPoint(x: 0, y: line.frame.minY)],
                                                size: CGSize(width: width, height: layout.size.height), lineHeight: line.frame.height,
                                                string: text, paletteIdentity: palette, supported: true) else { return records }

        let id = "\(scope)/\(field).\(revision)"
        let generation = registry.register(id, prepared)
        staged[id] = generation
        style["host"] = .string(id)
        style["gen"] = .int(Int(generation))
        return .list([.record(style)])
    }
}
