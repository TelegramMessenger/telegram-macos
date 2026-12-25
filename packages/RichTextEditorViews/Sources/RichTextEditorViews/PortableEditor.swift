#if !os(macOS)
import Colors; import Foundation; import PlatformServices
import LoomCore; import LoomUI

protocol PaintedBlock: AnyObject {}

private let wordEdges = try? NSRegularExpression(pattern: "\\b", options: .useUnicodeWordBoundaries)

func wordRanges(in text: NSString) -> [NSRange] {
    let whole = NSRange(location: 0, length: text.length)
    var start = 0
    return ((wordEdges?.matches(in: text as String, range: whole) ?? []).map(\.range.location) + [text.length]).compactMap { end in
        defer { start = end }
        let range = NSRange(location: start, length: end - start)
        let isWord = text.substring(with: range).unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
        return isWord ? range : nil
    }
}

extension PlatformColor {
    var cgColor: LoomColor {
        let color = sRGB
        return LoomColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alpha)
    }
}

extension LoomCoreTextBackend.Label.Span {
    var hasAttachment: Bool { spacer != nil }
    mutating func attach(_ value: AnyObject?) {}
}

extension LoomContextInk {
    var attachmentPicture: AnyObject? { attachmentImage()?.cgImage }
}

extension NSMutableAttributedString {
    func replaceUnits(in range: NSRange, with text: NSAttributedString) {
        let units = Array(string.utf16), end = NSMaxRange(range)
        let result = NSMutableAttributedString(string: String(decoding: units[..<range.location] + Array(text.string.utf16) + units[end...], as: UTF16.self))
        func copy(_ source: NSAttributedString, _ part: NSRange, by shift: Int) {
            guard part.length > 0 else { return }
            source.enumerateAttributes(in: part) { fields, run, _ in
                result.setAttributes(fields, range: NSRange(location: run.location + shift, length: run.length))
            }
        }
        copy(self, NSRange(location: 0, length: range.location), by: 0)
        copy(text, NSRange(location: 0, length: text.length), by: range.location)
        copy(self, NSRange(location: end, length: units.count - end), by: text.length - range.length)
        setAttributedString(result)
    }
}

extension LoomFont {
    var stored: Any { [self] as NSArray }
    static func stored(_ value: Any?) -> LoomFont? { attribute((value as? NSArray)?.firstObject) }

    var hasColorGlyphs: Bool { false }

    func styled(bold: Bool? = nil, italic: Bool? = nil, weight: LoomFontWeight? = nil) -> LoomFont {
        var face = face
        if let bold { face.weight = bold ? .bold : .regular }
        if let italic { face.isItalic = italic }
        if let weight { face.weight = weight }
        return face == self.face ? self : LoomFont(face: face, size: pointSize)
    }
}

extension LoomCoreTextBackend.Label {
    var inkMetrics: TextLineMetrics {
        let font = firstFont
        return TextLineMetrics(width: size.width, ascent: font?.ascender ?? 0, descent: -(font?.descender ?? 0), leading: 0)
    }

    func fitting(width: CGFloat) -> (label: Self, truncated: Bool) {
        guard length > 0, width > 0 else { return (self, length > 0) }
        guard size.width > width else { return (self, false) }
        func cut(_ count: Int) -> Self {
            let result = NSMutableAttributedString(attributedString: bridged)
            result.replaceCharacters(in: NSRange(location: count, length: length - count), with: "\u{2026}")
            return Self(input: result)
        }
        let ends = string.indices.dropFirst().map { $0.utf16Offset(in: string) }
        var low = 0, high = ends.count
        while low < high {
            let middle = (low + high) / 2
            if cut(ends[middle]).size.width <= width { low = middle + 1 } else { high = middle }
        }
        return (cut(low == 0 ? 0 : ends[low - 1]), true)
    }
}

final class UndoManager {
    private enum Phase { case idle, undoing, redoing }
    private var done: [[() -> Void]] = [], undone: [[() -> Void]] = [], open: [() -> Void]?
    private var depth = 0, phase = Phase.idle
    var levelsOfUndo = 0
    var groupsByEvent = true

    var canUndo: Bool { !done.isEmpty || open?.isEmpty == false }
    var canRedo: Bool { !undone.isEmpty }

    func registerUndo<Target: AnyObject>(withTarget target: Target, handler: @escaping (Target) -> Void) {
        let action = { [weak target] in if let target { handler(target) } }
        if open != nil { open?.append(action) } else { keep([action]) }
    }

    func beginUndoGrouping() {
        depth += 1
        open = open ?? []
    }

    func endUndoGrouping() {
        depth -= 1
        guard depth == 0, let group = open else { return }
        open = nil
        if !group.isEmpty { keep(group) }
    }

    func undo() { perform(.undoing) { done.popLast() } }
    func redo() { perform(.redoing) { undone.popLast() } }

    private func perform(_ next: Phase, _ take: () -> [() -> Void]?) {
        guard phase == .idle, depth == 0, let group = take() else { return }
        phase = next
        beginUndoGrouping()
        for action in group.reversed() { action() }
        endUndoGrouping()
        phase = .idle
    }

    private func keep(_ group: [() -> Void]) {
        if phase == .undoing { return undone.append(group) }
        if phase == .idle { undone.removeAll() }
        done.append(group)
        if levelsOfUndo > 0, done.count > levelsOfUndo { done.removeFirst(done.count - levelsOfUndo) }
    }
}
#endif
