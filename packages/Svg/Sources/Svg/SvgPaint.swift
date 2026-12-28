import Foundation
import TelegramRust

typealias SvgTint = SIMD4<Float>

struct SvgPaint {
    enum Ink {
        case none, current, tint(SvgTint), context(isStroke: Bool)
    }

    let ink: Ink
    let server: SvgText?
    var isNone: Bool { if case .none = ink { server == nil } else { false } }

    init(_ tint: SvgTint) { (ink, server) = (.tint(tint), nil) }

    init?(_ text: SvgText) {
        server = text.reference
        let isLink = text.starts(Array("url(".utf8), at: text.startIndex, ignoresCase: true)
        let rest = isLink ? text.firstIndex(of: UInt8(ascii: ")")).map { text[($0 + 1)...].trimmed } ?? [] : text
        if rest.isWord("none") {
            ink = .none
        } else if rest.isWord("currentcolor") {
            ink = .current
        } else if let tint = svgTint(rest) {
            ink = .tint(tint)
        } else if rest.isWord("context-fill") || rest.isWord("context-stroke") {
            ink = .context(isStroke: rest.isWord("context-stroke"))
        } else if isLink {
            ink = .none
        } else {
            return nil
        }
    }

    func tint(_ current: SvgTint) -> SvgTint? {
        switch ink {
        case .none, .context: nil
        case .current: current
        case let .tint(tint): tint
        }
    }
}

extension ArraySlice where Element == UInt8 {
    var trimmed: SvgText {
        guard let first = firstIndex(where: { !svgIsSpace($0) }), let last = lastIndex(where: { !svgIsSpace($0) }) else { return [] }
        return self[first ... last]
    }

    var words: [SvgText] { split(whereSeparator: svgIsSpace) }

    var reference: SvgText? {
        guard starts(Array("url(".utf8), at: startIndex, ignoresCase: true), let end = firstIndex(of: UInt8(ascii: ")")) else { return nil }
        let name = self[(startIndex + 4) ..< end].filter { !svgIsSpace($0) && $0 != UInt8(ascii: "\"") && $0 != UInt8(ascii: "'") }
        return name.first == UInt8(ascii: "#") ? name.dropFirst() : nil
    }

    func isWord(_ word: String) -> Bool { count == word.utf8.count && starts(Array(word.utf8), at: startIndex, ignoresCase: true) }

    var fraction: Float? { startsNumber(at: startIndex) ? Float(Swift.max(0, Swift.min(1, last == UInt8(ascii: "%") ? number / 100 : number))) : nil }

    var numbers: [(value: Double, isPercent: Bool)] {
        var index = startIndex, result: [(value: Double, isPercent: Bool)] = []
        while index < endIndex {
            guard startsNumber(at: index) else {
                index += 1
                continue
            }
            let value = nextNumber(&index).number
            result.append((value, byte(index) == UInt8(ascii: "%")))
        }
        return result
    }
}

func svgTint(_ text: SvgText) -> SvgTint? {
    guard !text.isEmpty, text.count <= 64 else { return nil }
    var tint = SvgTint.zero
    guard telegram_svg_tint(0, Array(text), text.count, &tint, 16) == TELEGRAM_RUST_DONE else { return nil }
    return tint
}
