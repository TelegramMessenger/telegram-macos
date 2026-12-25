import Foundation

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
        let isLink = text.count >= 4 && text.starts("url(".utf8, at: text.startIndex, ignoresCase: true)
        server = isLink ? text.reference : nil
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
        var first = startIndex, last = endIndex
        while first < last, svgIsSpace(self[first]) { first &+= 1 }
        while last > first, svgIsSpace(self[last &- 1]) { last &-= 1 }
        return self[first ..< last]
    }

    var words: [SvgText] { split(whereSeparator: svgIsSpace) }

    var reference: SvgText? {
        guard starts("url(".utf8, at: startIndex, ignoresCase: true), let end = firstIndex(of: UInt8(ascii: ")")) else { return nil }
        let name = self[(startIndex + 4) ..< end].filter { !svgIsSpace($0) && $0 != UInt8(ascii: "\"") && $0 != UInt8(ascii: "'") }
        return name.first == UInt8(ascii: "#") ? name.dropFirst() : nil
    }

    @inline(__always)
    func isWord(_ word: String) -> Bool {
        let utf8 = word.utf8
        return count == utf8.count && starts(utf8, at: startIndex, ignoresCase: true)
    }

    var fraction: Float? { startsNumber(at: startIndex) ? Float(Swift.max(0, Swift.min(1, last == UInt8(ascii: "%") ? number / 100 : number))) : nil }

    var numbers: [(value: Double, isPercent: Bool)] {
        var index = startIndex, result: [(value: Double, isPercent: Bool)] = []
        while index < endIndex {
            guard startsNumber(at: index) else {
                index &+= 1
                continue
            }
            let value = nextValue(&index)
            result.append((value, byte(index) == UInt8(ascii: "%")))
        }
        return result
    }
}

@inline(__always)
private func svgHexDigit(_ byte: UInt8) -> Int? {
    if byte >= 48 && byte <= 57 { return Int(byte - 48) }
    if byte >= 97 && byte <= 102 { return Int(byte - 87) }
    if byte >= 65 && byte <= 70 { return Int(byte - 55) }
    return nil
}

func svgTint(_ text: SvgText) -> SvgTint? {
    guard !text.isEmpty, text.count <= 64 else { return nil }
    if text[text.startIndex] == UInt8(ascii: "#") {
        var end = text.startIndex &+ 1
        while end < text.endIndex, !svgIsSpace(text[end]), text[end] != UInt8(ascii: "(") { end &+= 1 }
        let s = text.startIndex &+ 1, len = end &- s
        switch len {
        case 6:
            guard let r0 = svgHexDigit(text[s]), let r1 = svgHexDigit(text[s &+ 1]),
                  let g0 = svgHexDigit(text[s &+ 2]), let g1 = svgHexDigit(text[s &+ 3]),
                  let b0 = svgHexDigit(text[s &+ 4]), let b1 = svgHexDigit(text[s &+ 5]) else { return nil }
            return SvgTint(Float(b0 * 16 + b1) / 255, Float(g0 * 16 + g1) / 255, Float(r0 * 16 + r1) / 255, 1)
        case 3:
            guard let r = svgHexDigit(text[s]), let g = svgHexDigit(text[s &+ 1]), let b = svgHexDigit(text[s &+ 2]) else { return nil }
            return SvgTint(Float(b * 17) / 255, Float(g * 17) / 255, Float(r * 17) / 255, 1)
        case 8:
            guard let r0 = svgHexDigit(text[s]), let r1 = svgHexDigit(text[s &+ 1]),
                  let g0 = svgHexDigit(text[s &+ 2]), let g1 = svgHexDigit(text[s &+ 3]),
                  let b0 = svgHexDigit(text[s &+ 4]), let b1 = svgHexDigit(text[s &+ 5]),
                  let a0 = svgHexDigit(text[s &+ 6]), let a1 = svgHexDigit(text[s &+ 7]) else { return nil }
            return SvgTint(Float(b0 * 16 + b1) / 255, Float(g0 * 16 + g1) / 255, Float(r0 * 16 + r1) / 255, Float(a0 * 16 + a1) / 255)
        case 4:
            guard let r = svgHexDigit(text[s]), let g = svgHexDigit(text[s &+ 1]), let b = svgHexDigit(text[s &+ 2]), let a = svgHexDigit(text[s &+ 3]) else { return nil }
            return SvgTint(Float(b * 17) / 255, Float(g * 17) / 255, Float(r * 17) / 255, Float(a * 17) / 255)
        default: return nil
        }
    }
    func part(_ value: Double) -> Float { Float(max(0, min(1, value))) }
    let word = String(decoding: text.prefix { !svgIsSpace($0) && $0 != UInt8(ascii: "(") }, as: UTF8.self).lowercased()
    if ["rgb", "rgba", "hsl", "hsla"].contains(word) {
        let values = text.numbers
        guard values.count == 3 || values.count == 4 else { return nil }
        let alpha = values.count > 3 ? part(values[3].isPercent ? values[3].value / 100 : values[3].value) : 1
        if word.hasPrefix("rgb") {
            let parts = values.map { part($0.value / ($0.isPercent ? 100 : 255)) }
            return SvgTint(parts[2], parts[1], parts[0], alpha)
        }
        let turn = values[0].value.truncatingRemainder(dividingBy: 360) / 30 + 12, light = Double(part(values[2].value / 100)), reach = Double(part(values[1].value / 100)) * min(light, 1 - light)
        let parts = [4.0, 8, 0].map { start -> Float in
            let step = (start + turn).truncatingRemainder(dividingBy: 12)
            return part(light - reach * max(-1, min(step - 3, 9 - step, 1)))
        }
        return SvgTint(parts[0], parts[1], parts[2], alpha)
    }
    if word == "transparent" { return .zero }
    return svgColorNames[word].map { SvgTint(Float($0 & 255) / 255, Float($0 >> 8 & 255) / 255, Float($0 >> 16) / 255, 1) }
}

private let svgColorNames: [String: Int] = {
    let table = """
    aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a
    burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b
    darkgoldenrod b8860b darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f darkorange ff8c00 darkorchid 9932cc darkred 8b0000
    darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff
    dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22 fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520
    gray 808080 green 008000 greenyellow adff2f grey 808080 honeydew f0fff0 hotpink ff69b4 indianred cd5c5c indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5
    lawngreen 7cfc00 lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3 lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1
    lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32 linen faf0e6
    magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3 mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a
    mediumturquoise 48d1cc mediumvioletred c71585 midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080 oldlace fdf5e6 olive 808000
    olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6 palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9
    peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399 red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460
    seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c
    teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3 white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
    """.split(whereSeparator: \.isWhitespace)
    return Dictionary(uniqueKeysWithValues: stride(from: 0, to: table.count, by: 2).map { (String(table[$0]), Int(table[$0 + 1], radix: 16) ?? 0) })
}()
