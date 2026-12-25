struct SvgLook {
    struct Own {
        var opacity: Float = 1, stopOpacity: Float = 1
        var stopColor = SvgPaint(SvgTint(0, 0, 0, 1))
        var isShown = true, overflows = false, isAlphaMask = false
        var clip: SvgText?, mask: SvgText?
        var matrix: SvgMatrix?
    }

    private static let mostDashes = 1024

    private(set) var own = Own()
    private(set) var color = SvgTint(0, 0, 0, 1)
    private(set) var fill = SvgPaint(SvgTint(0, 0, 0, 1)), stroke: SvgPaint?
    private(set) var fillOpacity: Float = 1, strokeOpacity: Float = 1
    private(set) var width: Float = 1, miterLimit: Float = 4, cap: Int32 = 0, join: Int32 = 0
    private(set) var dashes: [Double] = [], dashOffset: Float = 0
    private(set) var fontSize: Float = 16
    private(set) var isEvenOdd = false, clipsEvenOdd = false, isVisible = true, strokesFirst = false
    private(set) var letters = SvgLetterLook(), markers = SvgMarkerLook()

    mutating func read(_ declarations: [SvgTree.Declaration], view: SIMD2<Float>) {
        own = Own()
        letters.start()
        let diagonal = ((view * view).sum() / 2).squareRoot()
        func length(_ value: SvgText, of whole: Float) -> Float? {
            guard value.startsNumber(at: value.startIndex) else { return nil }
            let result = value.pixels(fontSize: fontSize, from: 0, of: whole)
            return result.isFinite ? result : nil
        }
        let outer = fontSize
        for (name, value) in declarations where name.first == UInt8(ascii: "f") && (name.count == 4 || name.count == 9) {
            fontSize = SvgLetterLook.size(name, value, outer) ?? fontSize
        }
        for (name, value) in declarations {
            guard name.count >= 4 else { continue }
            if value.count == 7, value.isWord("inherit") { continue }
            let first = name[name.startIndex]
            switch name.count {
            case 4:
                if first == UInt8(ascii: "f"), name.equals("fill") { fill = SvgPaint(value) ?? fill }
                else if first == UInt8(ascii: "m"), name.equals("mask") { own.mask = value.reference }
                else if first == UInt8(ascii: "f"), name.equals("font") { letters.read(name, value, fontSize: fontSize) }
            case 5:
                if first == UInt8(ascii: "c"), name.equals("color") { color = svgTint(value) ?? color }
            case 6:
                if first == UInt8(ascii: "s"), name.equals("stroke") { stroke = SvgPaint(value) ?? stroke }
                else if first == UInt8(ascii: "m"), name.equals("marker") { markers.read(name, value) }
            case 7:
                if first == UInt8(ascii: "o"), name.equals("opacity") { own.opacity = value.fraction ?? own.opacity }
                else if first == UInt8(ascii: "d"), name.equals("display") { own.isShown = !value.isWord("none") }
            case 8:
                if first == UInt8(ascii: "o"), name.equals("overflow") { own.overflows = value.isWord("visible") || value.isWord("auto") }
            case 9:
                if first == UInt8(ascii: "f"), name.equals("fill-rule") {
                    if value.isWord("nonzero") { isEvenOdd = false } else if value.isWord("evenodd") { isEvenOdd = true }
                } else if first == UInt8(ascii: "c") {
                    if name.equals("clip-path") { own.clip = value.reference }
                    else if name.equals("clip-rule") {
                        if value.isWord("nonzero") { clipsEvenOdd = false } else if value.isWord("evenodd") { clipsEvenOdd = true }
                    }
                } else if first == UInt8(ascii: "m"), name.equals("mask-type") { own.isAlphaMask = value.isWord("alpha") }
                else if first == UInt8(ascii: "t"), name.equals("transform") { own.matrix = SvgMatrix(value) }
                else if first == UInt8(ascii: "d") || first == UInt8(ascii: "x") { letters.read(name, value, fontSize: fontSize) }
            case 10:
                if first == UInt8(ascii: "v"), name.equals("visibility") {
                    if value.isWord("visible") { isVisible = true } else if value.isWord("hidden") || value.isWord("collapse") { isVisible = false }
                } else if first == UInt8(ascii: "s"), name.equals("stop-color") { own.stopColor = SvgPaint(value) ?? own.stopColor }
                else if first == UInt8(ascii: "m") { markers.read(name, value) }
                else if first == UInt8(ascii: "f") { letters.read(name, value, fontSize: fontSize) }
            case 11:
                if first == UInt8(ascii: "p"), name.equals("paint-order") {
                    var valid = true, firstNonMarker: Int?
                    for word in value.prefix(64).words {
                        let code: Int
                        if word.isWord("normal") { code = 0 }
                        else if word.isWord("fill") { code = 1 }
                        else if word.isWord("stroke") { code = 2 }
                        else if word.isWord("markers") { code = 3 }
                        else { valid = false; break }
                        if firstNonMarker == nil, code != 3 { firstNonMarker = code }
                    }
                    if valid { strokesFirst = firstNonMarker == 2 }
                } else if first == UInt8(ascii: "f") || first == UInt8(ascii: "t") || first == UInt8(ascii: "w") {
                    letters.read(name, value, fontSize: fontSize)
                }
            case 12:
                if first == UInt8(ascii: "f"), name.equals("fill-opacity") { fillOpacity = value.fraction ?? fillOpacity }
                else if first == UInt8(ascii: "s") {
                    if name.equals("stroke-width") { width = length(value, of: diagonal).flatMap { $0 < 0 ? nil : $0 } ?? width }
                    else if name.equals("stop-opacity") { own.stopOpacity = value.fraction ?? own.stopOpacity }
                } else if first == UInt8(ascii: "m") { markers.read(name, value) }
                else if first == UInt8(ascii: "w") { letters.read(name, value, fontSize: fontSize) }
            case 14:
                if first == UInt8(ascii: "s") {
                    if name.equals("stroke-opacity") { strokeOpacity = value.fraction ?? strokeOpacity }
                    else if name.equals("stroke-linecap") {
                        if value.isWord("butt") { cap = 0 } else if value.isWord("round") { cap = 1 } else if value.isWord("square") { cap = 2 }
                    }
                } else if first == UInt8(ascii: "l") || first == UInt8(ascii: "b") { letters.read(name, value, fontSize: fontSize) }
            case 15:
                if first == UInt8(ascii: "s"), name.equals("stroke-linejoin") {
                    if value.isWord("miter") { join = 0 } else if value.isWord("round") { join = 1 } else if value.isWord("bevel") { join = 2 }
                }
            case 16:
                if first == UInt8(ascii: "s"), name.equals("stroke-dasharray") {
                    let parts = value.split(maxSplits: Self.mostDashes) { svgIsSpace($0) || $0 == UInt8(ascii: ",") }.map { length($0, of: diagonal) ?? -1 }
                    dashes = parts.count <= Self.mostDashes && parts.allSatisfy { $0 >= 0 } && parts.contains { $0 > 0 } ? (parts + (parts.count % 2 == 0 ? [] : parts)).map(Double.init) : []
                }
            case 17:
                if first == UInt8(ascii: "s") {
                    if name.equals("stroke-miterlimit") { miterLimit = length(value, of: 0).flatMap { $0 < 1 ? nil : $0 } ?? miterLimit }
                    else if name.equals("stroke-dashoffset") { dashOffset = length(value, of: diagonal) ?? dashOffset }
                } else if first == UInt8(ascii: "d") { letters.read(name, value, fontSize: fontSize) }
            case 18:
                if first == UInt8(ascii: "a") { letters.read(name, value, fontSize: fontSize) }
            default: break
            }
        }
    }
}
