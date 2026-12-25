struct SvgLook {
    struct Own {
        var opacity: Float = 1, stopOpacity: Float = 1
        var stopColor = SvgPaint(SvgTint(0, 0, 0, 1))
        var isShown = true, overflows = false, isAlphaMask = false
        var clip: SvgText?, mask: SvgText?, filter: SvgText?, clipShape: SvgText?
        var blend = SvgBlend.normal, isIsolated = false
        var floodColor = SvgPaint(SvgTint(0, 0, 0, 1)), floodOpacity: Float = 1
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
    private(set) var isEvenOdd = false, clipsEvenOdd = false, isVisible = true, strokesFirst = false, isLinearFilter = true, isSmooth = true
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
        func choice(_ value: SvgText, _ words: String...) -> Int32? { words.firstIndex(where: value.isWord).map(Int32.init) }
        let outer = fontSize
        for (name, value) in declarations { fontSize = SvgLetterLook.size(name, value, outer) ?? fontSize }
        for (name, value) in declarations where !value.isWord("inherit") {
            switch String(decoding: name.prefix(32), as: UTF8.self) {
            case "color": color = svgTint(value) ?? color
            case "fill": fill = SvgPaint(value) ?? fill
            case "stroke": stroke = SvgPaint(value) ?? stroke
            case "fill-opacity": fillOpacity = value.fraction ?? fillOpacity
            case "stroke-opacity": strokeOpacity = value.fraction ?? strokeOpacity
            case "stroke-width": width = length(value, of: diagonal).flatMap { $0 < 0 ? nil : $0 } ?? width
            case "stroke-miterlimit": miterLimit = length(value, of: 0).flatMap { $0 < 1 ? nil : $0 } ?? miterLimit
            case "stroke-linecap": cap = choice(value, "butt", "round", "square") ?? cap
            case "stroke-linejoin": join = choice(value, "miter", "round", "bevel") ?? join
            case "stroke-dashoffset": dashOffset = length(value, of: diagonal) ?? dashOffset
            case "stroke-dasharray":
                let parts = value.split(maxSplits: Self.mostDashes) { svgIsSpace($0) || $0 == UInt8(ascii: ",") }.map { length($0, of: diagonal) ?? -1 }
                dashes = parts.count <= Self.mostDashes && parts.allSatisfy { $0 >= 0 } && parts.contains { $0 > 0 } ? (parts + (parts.count % 2 == 0 ? [] : parts)).map(Double.init) : []
            case "fill-rule": isEvenOdd = choice(value, "nonzero", "evenodd").map { $0 == 1 } ?? isEvenOdd
            case "clip-rule": clipsEvenOdd = choice(value, "nonzero", "evenodd").map { $0 == 1 } ?? clipsEvenOdd
            case "visibility": isVisible = choice(value, "visible", "hidden", "collapse").map { $0 == 0 } ?? isVisible
            case "paint-order":
                let order = value.prefix(64).words.map { choice($0, "normal", "fill", "stroke", "markers") }
                if !order.contains(nil) { strokesFirst = order.first { $0 != 3 } == 2 }
            case "opacity": own.opacity = value.fraction ?? own.opacity
            case "display": own.isShown = !value.isWord("none")
            case "overflow": own.overflows = value.isWord("visible") || value.isWord("auto")
            case "clip-path": (own.clip, own.clipShape) = (value.reference, value.contains(UInt8(ascii: "(")) ? value : nil)
            case "mask": own.mask = value.reference
            case "filter": own.filter = value.isWord("none") ? nil : value
            case "mix-blend-mode": own.blend = SvgBlend(value) ?? own.blend
            case "isolation": own.isIsolated = value.isWord("isolate")
            case "flood-color": own.floodColor = SvgPaint(value) ?? own.floodColor
            case "flood-opacity": own.floodOpacity = value.fraction ?? own.floodOpacity
            case "color-interpolation-filters": isLinearFilter = choice(value, "srgb", "linearrgb", "auto").map { $0 > 0 } ?? isLinearFilter
            case "image-rendering": isSmooth = choice(value, "pixelated", "crisp-edges", "optimizespeed") == nil
            case "mask-type": own.isAlphaMask = value.isWord("alpha")
            case "transform": own.matrix = SvgMatrix(value)
            case "stop-color": own.stopColor = SvgPaint(value) ?? own.stopColor
            case "stop-opacity": own.stopOpacity = value.fraction ?? own.stopOpacity
            case let name:
                letters.read(name, value, fontSize: fontSize)
                markers.read(name, value)
            }
        }
    }
}
