import AppKit
import CoreText
import LoomCore
import LoomUI

public final class CallCaptionPresentation {
    private struct Line {
        let text: String
        let glyphs: CTLine
        let ink: CGRect
    }

    private struct Key: Equatable {
        let text: String
        let width: CGFloat
        let height: CGFloat
    }

    private static let font = NSFont.systemFont(ofSize: 15, weight: .medium)
    private static let horizontalInset: CGFloat = 14
    private static let verticalInset: CGFloat = 9

    private let registration = "callCaption/\(UUID())"
    private var previous: (key: Key, value: Value)?

    public init() {}

    public func value(_ text: String, width: CGFloat, height: CGFloat) -> Value {
        let key = Key(text: text,
                      width: min(560, floor(width)) - 2 * Self.horizontalInset,
                      height: min(72, floor(height)) - 2 * Self.verticalInset)
        if let previous, previous.key == key {
            return previous.value
        }
        guard let layout = Self.measure(key) else {
            LoomHostText.shared.unregister(registration)
            previous = (key, .null)
            return .null
        }
        let generation = LoomHostText.shared.register(registration, layout.withFixedColors())
        let text = layout.string as String
        let value: Value = .record([
            "width": .double(Double(layout.size.width)),
            "height": .double(Double(layout.size.height)),
            "text": .string(text),
            "spans": .list([.record([
                "text": .string(text),
                "host": .string(registration),
                "gen": .int(Int(generation)),
            ])]),
        ])
        previous = (key, value)
        return value
    }

    public func clear() {
        previous = nil
        LoomHostText.shared.unregister(registration)
    }

    deinit {
        LoomHostText.shared.unregister(registration)
    }

    private static func measure(_ key: Key) -> LoomHostTextLayout? {
        guard !key.text.isEmpty, key.width.isFinite, key.width > 0, key.height.isFinite, key.height > 0 else {
            return nil
        }
        let wrapped = key.text.split(separator: "\n").prefix(2).map { wrap(String($0), width: key.width) }
        return layout(wrapped, limit: 2, availableHeight: key.height)
            ?? layout(wrapped, limit: 1, availableHeight: key.height)
    }

    private static func wrap(_ text: String, width: CGFloat) -> [Line] {
        let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let typesetter = CTTypesetterCreateWithAttributedString(attr)
        let characters = text as NSString
        var lines: [Line] = []
        var offset = 0
        while offset < characters.length {
            let length = CTTypesetterSuggestLineBreak(typesetter, offset, Double(width))
            guard length > 0 else { break }
            let glyphs = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: length))
            let ink = CTLineGetImageBounds(glyphs, nil)
            if !ink.isEmpty {
                let line = characters.substring(with: NSRange(location: offset, length: length))
                lines.append(Line(text: line.trimmingCharacters(in: .whitespaces), glyphs: glyphs, ink: ink))
            }
            offset += length
        }
        return lines
    }

    private static func layout(_ wrapped: [[Line]], limit: Int, availableHeight: CGFloat) -> LoomHostTextLayout? {
        var lines: [Line] = []
        for speaker in wrapped {
            lines.append(contentsOf: speaker.suffix(limit - lines.count))
            if lines.count == limit { break }
        }
        guard !lines.isEmpty else { return nil }

        let advance = lines.count == 2 ? max(20, lines[1].ink.maxY - lines[0].ink.minY + 2) : 20
        let ink = lines.enumerated().reduce(CGRect.null) {
            $0.union($1.element.ink.offsetBy(dx: 0, dy: -CGFloat($1.offset) * advance))
        }
        let inkHeight = max(ink.height, lines.count == 2 ? 36 : 16)
        guard inkHeight <= availableHeight else { return nil }

        let width = ceil(lines.map(\.ink.width).max() ?? 0) + 2 * horizontalInset
        let height = ceil(inkHeight) + 2 * verticalInset
        let baseline = (height + ink.height) / 2 + ink.minY
        let origins = lines.enumerated().map { index, line in
            CGPoint(x: (width - line.ink.width) / 2 - line.ink.minX, y: baseline + CGFloat(index) * advance)
        }
        return LoomHostTextLayout(lines: lines.map(\.glyphs), origins: origins,
                                  size: CGSize(width: width, height: height), lineHeight: advance,
                                  string: NSAttributedString(string: lines.map(\.text).joined(separator: " ")),
                                  paletteIdentity: 0, supported: true)
    }
}
