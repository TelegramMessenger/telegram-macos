import Foundation

struct SvgClipShape {
    let name: String, attributes: [(name: String, value: SvgText)], isEvenOdd: Bool

    init?(_ text: SvgText, _ box: SvgRect, fontSize: Float) {
        guard let open = text.firstIndex(of: UInt8(ascii: "(")), let end = text.lastIndex(of: UInt8(ascii: ")")), open < end else { return nil }
        let size = box.size, body = text[(open + 1) ..< end], words = body.split { svgIsSpace($0) || $0 == UInt8(ascii: ",") }
        func value(_ word: SvgText?, of whole: Double) -> Double? {
            guard let word, word.startsNumber(at: word.startIndex) else { return nil }
            let value = Double(word.pixels(fontSize: fontSize, from: 0, of: Float(whole)))
            return value.isFinite ? value : nil
        }
        func place(_ word: SvgText, _ names: [String], of whole: Double) -> Double? { names.firstIndex(where: word.isWord).map { whole * Double($0) / 2 } ?? value(word, of: whole) }
        func made(_ name: String, _ values: [(String, Double)], isEvenOdd: Bool = false) -> SvgClipShape { SvgClipShape(name: name, attributes: values.map { ($0.0, Array("\($0.1)".utf8)[...]) }, isEvenOdd: isEvenOdd) }
        switch String(decoding: text[..<open].prefix(16), as: UTF8.self).lowercased() {
        case let kind where kind == "circle" || kind == "ellipse":
            let split = words.firstIndex { $0.isWord("at") } ?? words.count, sizes = words[..<split], columns = ["left", "center", "right"], rows = ["top", "center", "bottom"]
            var spot = Array(words[split...].dropFirst())
            guard spot.count < 3, sizes.isEmpty || sizes.count == (kind == "circle" ? 1 : 2) else { return nil }
            spot += repeatElement(Array("center".utf8)[...], count: 2 - spot.count)
            if rows.contains(where: spot[0].isWord), columns.contains(where: spot[1].isWord) { spot.swapAt(0, 1) }
            guard let x = place(spot[0], columns, of: size.x), let y = place(spot[1], rows, of: size.y) else { return nil }
            let gaps = [[abs(x), abs(size.x - x)], [abs(y), abs(size.y - y)]]
            func radius(_ word: SvgText?, _ gaps: [Double], of whole: Double) -> Double? { word == nil || word?.isWord("closest-side") == true ? gaps.min() : word?.isWord("farthest-side") == true ? gaps.max() : value(word, of: whole).flatMap { $0 < 0 ? nil : $0 } }
            let isRound = kind == "circle", diagonal = ((size * size).sum() / 2).squareRoot()
            guard let wide = radius(sizes.first, isRound ? gaps[0] + gaps[1] : gaps[0], of: isRound ? diagonal : size.x), let high = isRound ? wide : radius(sizes.last, gaps[1], of: size.y) else { return nil }
            self = made("ellipse", [("cx", box.low.x + x), ("cy", box.low.y + y), ("rx", wide), ("ry", high)])
        case "inset":
            let split = words.firstIndex { $0.isWord("round") } ?? words.count, gaps = words[..<split], round = words[split...].dropFirst().first
            guard (1 ... 4).contains(gaps.count) else { return nil }
            let sides = (0 ..< 4).map { index in gaps[index < gaps.count ? index : index == 3 && gaps.count > 1 ? 1 : 0] }
            guard let top = value(sides[0], of: size.y), let right = value(sides[1], of: size.x), let bottom = value(sides[2], of: size.y), let left = value(sides[3], of: size.x) else { return nil }
            self = made("rect", [("x", box.low.x + left), ("y", box.low.y + top), ("width", max(0, size.x - left - right)), ("height", max(0, size.y - top - bottom)), ("rx", value(round, of: size.x) ?? 0), ("ry", value(round, of: size.y) ?? 0)])
        case "polygon":
            let rule = words.first.flatMap { word in ["nonzero", "evenodd"].first(where: word.isWord) }, points = words.dropFirst(rule == nil ? 0 : 1).enumerated().map { value($1, of: $0 % 2 == 0 ? size.x : size.y) }
            guard points.count % 2 == 0, points.count >= 2, points.allSatisfy({ $0 != nil }) else { return nil }
            let text = points.enumerated().map { "\(($1 ?? 0) + ($0 % 2 == 0 ? box.low.x : box.low.y))" }.joined(separator: " ")
            self = SvgClipShape(name: "polygon", attributes: [("points", Array(text.utf8)[...])], isEvenOdd: rule == "evenodd")
        default: return nil
        }
    }

    private init(name: String, attributes: [(name: String, value: SvgText)], isEvenOdd: Bool) { (self.name, self.attributes, self.isEvenOdd) = (name, attributes, isEvenOdd) }
}
