import Cocoa
import CoreText
import TGUIKit
import LoomCore
import LoomUI

final class ChatInputAccessoryHostText {
    struct Measurement: Equatable {
        let layout: TextViewLayout
        let line: TextViewLine?
        let lineFrame: CGRect?
        let lineFlush: CGFloat?
        let size: CGSize
        let constrainedWidth: CGFloat

        init(_ layout: TextViewLayout) {
            self.layout = layout
            line = layout.lines.first
            lineFrame = line?.frame
            lineFlush = line?.penFlush
            size = layout.layoutSize
            constrainedWidth = layout.constrainedWidth
        }

        static func == (lhs: Measurement, rhs: Measurement) -> Bool {
            lhs.layout === rhs.layout && lhs.line === rhs.line && lhs.lineFrame == rhs.lineFrame
                && lhs.lineFlush == rhs.lineFlush && lhs.size == rhs.size && lhs.constrainedWidth == rhs.constrainedWidth
        }
    }

    private let registry = LoomHostText.shared
    private let scope = "chatAccessory.\(UUID().uuidString)"
    private var displayed: [String: UInt64] = [:]
    private var staged: [String: UInt64] = [:]
    private var revision = 0

    var isCurrent: Bool {
        displayed.allSatisfy { registry.entry($0.key)?.generation == $0.value }
    }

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
        for id in displayed.keys { registry.unregister(id) }
        for id in staged.keys { registry.unregister(id) }
    }

    func span(_ field: String, layout: TextViewLayout, width: CGFloat, palette: Int) -> Value? {
        let text = layout.attributedString
        guard text.length > 0, layout.lines.count == 1, let line = layout.lines.first,
              !line.isRTL, line.penFlush == 0, layout.penFlush == 0, layout.cutout == nil,
              layout.isPerfectSized, line.range == NSRange(location: 0, length: text.length),
              layout.blockQuotes.isEmpty, !layout.hasBlock, layout.maskBlockImage.1 == nil,
              layout.embeddedItems.isEmpty, layout.toolTipRects.isEmpty, layout.maxGlyphDrawCount == nil,
              !layout.isBigEmoji, !layout.selectedRange.hasSelectText,
              !layout.additionalSelections.contains(where: \.hasSelectText),
              layout.layoutSize.width > 0, layout.layoutSize.height > 0, width.isFinite,
              ceil(layout.layoutSize.width) - width <= 0.5 else { return nil }

        var style: [String: Value]?
        var compatible = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, stop in
            guard attributes.keys.allSatisfy({ $0 == .font || $0 == .foregroundColor || $0 == .selectedColor }),
                  let font = attributes[.font] as? NSFont,
                  let color = attributes[.foregroundColor] as? NSColor,
                  attributes[.selectedColor] == nil || attributes[.selectedColor] is NSColor else {
                compatible = false
                stop.pointee = true
                return
            }
            let traits = font.fontDescriptor.symbolicTraits
            let run: [String: Value] = [
                "size": .double(Double(font.pointSize)),
                "weight": .string(ChatInputAccessoryLoomContent.weight(font)),
                "color": .string(ChatInputAccessoryLoomContent.color(color)),
                "italic": .bool(traits.contains(.italic)),
                "mono": .bool(traits.contains(.monoSpace)),
            ]
            if let style, style != run {
                compatible = false
                stop.pointee = true
            } else {
                style = run
            }
        }
        guard compatible, var style,
              let prepared = LoomHostTextLayout(lines: [line.line], origins: [line.frame.origin],
                                                size: layout.layoutSize, lineHeight: line.frame.height,
                                                string: text, paletteIdentity: palette, supported: true) else { return nil }

        let id = "\(scope)/\(field).\(revision)"
        let generation = registry.register(id, prepared)
        staged[id] = generation
        style["text"] = .string(text.string)
        style["host"] = .string(id)
        style["gen"] = .int(Int(generation))
        return .list([.record(LoomRecord(style))])
    }
}
