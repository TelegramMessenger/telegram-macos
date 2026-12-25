import Foundation

public struct SvgColorPicture {
    private static let mostBytes = 1 << 23

    public let size: CGSize
    private let tree: SvgTree, frame: SvgFrame?, fonts: SvgFonts

    public init?(_ data: Data, fonts: @escaping SvgFonts = { _ in [] }) {
        guard data.count <= Self.mostBytes, let tree = SvgTree([UInt8](data)), let canvas = SvgCanvas(size: CGSize(width: 1, height: 1), scale: 1) else { return nil }
        let root = tree.elements[0]
        func side(_ name: String) -> Float? {
            guard let value = root[name], value.startsNumber(at: value.startIndex), value.last != UInt8(ascii: "%") else { return nil }
            return value.pixels(fontSize: 16, from: 0, of: 0)
        }
        var frame = SvgFrame(root["viewBox"]), size = SIMD2(side("width") ?? 0, side("height") ?? 0)
        if frame == nil, size.x <= 0 || size.y <= 0 {
            guard let bounds = SvgPainter(tree, canvas, fonts).bounds(size), canvas.image() != nil else { return nil }
            frame = SvgFrame(bounds, size)
        }
        if let frame {
            let ratio = frame.size.x / frame.size.y
            if size.x <= 0, size.y <= 0 { size = frame.size }
            if size.x <= 0 { size.x = size.y * ratio }
            if size.y <= 0 { size.y = size.x / ratio }
        }
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return nil }
        (self.tree, self.frame, self.fonts, self.size) = (tree, frame, fonts, CGSize(width: CGFloat(size.x), height: CGFloat(size.y)))
    }

    public func image(scale: CGFloat) -> SvgImage? { SvgCanvas(size: size, scale: scale).flatMap { image(on: $0, scale: scale) } }

    func image(on canvas: SvgCanvas, scale: CGFloat) -> SvgImage? {
        SvgPainter(tree, canvas, fonts).paint(SIMD2(Float(size.width), Float(size.height)), frame, scale: scale)
        return canvas.image()
    }
}

extension AffineTransform {
    init(_ matrix: SvgMatrix) { self.init(m11: CGFloat(matrix.a), m12: CGFloat(matrix.b), m21: CGFloat(matrix.c), m22: CGFloat(matrix.d), tX: CGFloat(matrix.x), tY: CGFloat(matrix.y)) }

    var scale: Double { ((Double(m11) * Double(m11) + Double(m12) * Double(m12) + Double(m21) * Double(m21) + Double(m22) * Double(m22)) / 2).squareRoot() }

    func moved(_ point: SvgPoint) -> SvgPoint {
        SvgPoint(Double(m11) * point.x + Double(m21) * point.y + Double(tX), Double(m12) * point.x + Double(m22) * point.y + Double(tY))
    }
}

struct SvgFrame {
    let origin: SIMD2<Float>, size: SIMD2<Float>

    init?(_ text: SvgText?) {
        let values = (text?.numbers ?? []).map { Float($0.value) }
        guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { return nil }
        (origin, size) = (SIMD2(values[0], values[1]), SIMD2(values[2], values[3]))
    }

    init(_ bounds: SvgBounds, _ size: SIMD2<Float>) {
        origin = SIMD2(size.x > 0 ? 0 : bounds.left, size.y > 0 ? 0 : bounds.top)
        self.size = SIMD2(size.x > 0 ? size.x : bounds.right - bounds.left, size.y > 0 ? size.y : bounds.bottom - bounds.top)
    }

    func matrix(into room: SIMD2<Float>, _ aspect: SvgText?) -> SvgMatrix {
        var scale = room / size, gap = SIMD2<Float>.zero
        let aspect = aspect ?? []
        if !aspect.contains("none") {
            scale = SIMD2(repeating: aspect.contains("slice") ? scale.max() : scale.min())
            gap = room - size * scale
            gap.x *= aspect.contains("xMin") ? 0 : aspect.contains("xMax") ? 1 : 0.5
            gap.y *= aspect.contains("YMin") ? 0 : aspect.contains("YMax") ? 1 : 0.5
        }
        return SvgMatrix(a: scale.x, b: 0, c: 0, d: scale.y, x: gap.x - origin.x * scale.x, y: gap.y - origin.y * scale.y)
    }
}

struct SvgPainter {
    struct Spot {
        var look = SvgLook()
        var matrix: AffineTransform
        var view: SIMD2<Float>
        var room: (width: SvgText?, height: SvgText?) = (nil, nil), window: [SvgPoint] = []
        var opacity: Float = 1, isMasked = false, isClip = false
        var mask: SvgSheet?, sheets: [SvgSheet] = []
        var path: [Int] = [], user: [(spot: Spot, paths: [SvgPath])] = []
    }

    private typealias Ink = (paint: SvgPaint, opacity: Float, isStroke: Bool)

    private struct Content {
        var inks: [Ink] = [], hasMarkers = false, line: SvgLine?
        var count: Int { hasMarkers || line != nil ? 2 : inks.count }
    }

    static let depth = 64
    private static let tolerance = 0.04, mostMemory = 1 << 27
    private static let geometry: Set = ["d", "x", "y", "width", "height", "rx", "ry", "cx", "cy", "r", "x1", "y1", "x2", "y2", "points"]
    private static let white = SvgPaint(SvgTint(repeating: 1))

    let tree: SvgTree, canvas: SvgCanvas, type: SvgTypeCase

    init(_ tree: SvgTree, _ canvas: SvgCanvas, _ fonts: @escaping SvgFonts) { (self.tree, self.canvas, type) = (tree, canvas, SvgTypeCase(fonts)) }

    func bounds(_ size: SIMD2<Float>) -> SvgBounds? { enter(0, Spot(matrix: .identity, view: size)).flatMap(bounds) }

    func paint(_ size: SIMD2<Float>, _ frame: SvgFrame?, scale: CGFloat) {
        var spot = Spot(matrix: AffineTransform(scale: scale), view: size)
        if let frame {
            spot.matrix.prepend(AffineTransform(frame.matrix(into: size, tree.elements[0]["preserveAspectRatio"])))
            spot.view = frame.size
        }
        paint(0, spot)
    }

    var hasRoom: Bool { canvas.hasRoomAside }

    func paint(_ index: Int, _ parent: Spot) { apart(index) { draw(index, parent) } }

    @discardableResult
    private func apart<Result>(_ index: Int, _ draw: () -> Result?) -> Result? { tree.elements[index].isNamed("text") ? canvas.aside(draw) : draw() }

    private func draw(_ index: Int, _ parent: Spot) {
        guard var spot = enter(index, parent) else { return }
        defer { spot.sheets.forEach(canvas.release) }
        let children = children(spot), content = children.isEmpty ? content(tree.elements[index], spot) : nil, count = content?.count ?? children.count
        if !spot.isClip { spot.opacity *= spot.look.own.opacity }
        guard count > 0, spot.opacity > 0, cut(&spot) else { return }
        let isLayer = count > 1 && (spot.opacity < 1 || spot.isMasked), (opacity, mask) = (spot.opacity, spot.mask)
        if isLayer {
            canvas.begin()
            (spot.opacity, spot.mask, spot.isMasked) = (1, nil, false)
        }
        for child in children { paint(child, spot) }
        if let content { paint(content, spot) }
        if isLayer { canvas.end(opacity: opacity, inside: mask) }
    }

    private func content(_ element: SvgTree.Element, _ spot: Spot) -> Content? {
        guard !element.isNamed("text") else { return line(spot).map { Content(line: $0) } }
        guard element.isShape, spot.look.isVisible else { return nil }
        return Content(inks: inks(spot.look, isClip: spot.isClip), hasMarkers: !spot.isClip && !spot.look.markers.isEmpty)
    }

    private func cut(_ spot: inout Spot) -> Bool {
        if !spot.window.isEmpty {
            canvas.begin()
            canvas.paint([spot.window], isEvenOdd: false, .solid(SIMD4(repeating: 1)))
            guard cover(&spot, canvas.endAsMask(isAlpha: true, inside: spot.mask)) else { return false }
        }
        if let clip = tree.element(spot.look.own.clip, named: "clipPath"), !cover(&spot, mask(clip, spot, isClip: true)) { return false }
        if !spot.isClip, let mask = tree.element(spot.look.own.mask, named: "mask") {
            guard cover(&spot, self.mask(mask, spot, isClip: false)) else { return false }
            spot.isMasked = true
        }
        return true
    }

    private func paint(_ content: Content, _ spot: Spot) {
        guard let line = content.line else {
            guard !content.inks.isEmpty else {
                canvas.aside { paintMarkers(spot, self.paths(spot)) }
                return
            }
            let paths = paths(spot)
            paint(content.inks, paths, spot)
            if content.hasMarkers { canvas.aside { paintMarkers(spot, paths) } }
            return
        }
        var run = spot, next = 0
        while next < line.letters.count, hasRoom {
            run.look = line.looks[line.letters[next].look]
            if !spot.isClip { run.opacity = spot.opacity * line.fades[line.letters[next].look] }
            paint(inks(run.look, isClip: spot.isClip), paths(of: line, from: &next, spot.matrix), run, box: line.box)
        }
    }

    private func inks(_ look: SvgLook, isClip: Bool) -> [Ink] {
        if isClip { return [(Self.white, 1, false)] }
        let fill = (look.fill, look.fillOpacity, false), stroke = look.width > 0 ? look.stroke.map { ($0, look.strokeOpacity, true) } : nil
        return (look.strokesFirst ? [stroke, fill] : [fill, stroke]).compactMap { $0 }.filter { !$0.0.isNone }
    }

    private func paint(_ inks: [Ink], _ paths: [SvgPath], _ spot: Spot, box: SvgPath? = nil) {
        let look = spot.look, tolerance = Self.tolerance / spot.matrix.scale, lines = lines(paths, tolerance: tolerance, workOfAPoint: box == nil ? 16 : 2)
        for ink in inks {
            guard let shade = shade(ink.paint, opacity: ink.opacity * spot.opacity, spot, box.map { [$0] } ?? paths) else { continue }
            var polygons = ink.isStroke ? strokes(lines, look, tolerance: tolerance) : lines.map(\.points)
            for index in polygons.indices { for corner in polygons[index].indices { polygons[index][corner] = spot.matrix.moved(polygons[index][corner]) } }
            canvas.paint(polygons, isEvenOdd: !ink.isStroke && box == nil && (spot.isClip ? look.clipsEvenOdd : look.isEvenOdd), shade, inside: spot.mask)
        }
    }

    func window(_ room: SIMD2<Float>, _ matrix: AffineTransform) -> [SvgPoint] {
        window(from: .zero, to: room, matrix)
    }

    func window(from start: SIMD2<Float>, to end: SIMD2<Float>, _ matrix: AffineTransform) -> [SvgPoint] {
        [start, SIMD2(end.x, start.y), end, SIMD2(start.x, end.y)].map { matrix.moved(SvgPoint(Double($0.x), Double($0.y))) }
    }

    private func enter(_ index: Int, _ parent: Spot) -> Spot? {
        let element = tree.elements[index]
        guard parent.path.count < Self.depth else {
            canvas.refuse()
            return nil
        }
        guard canvas.allows(16), let declarations = tree.declarations(of: index, canvas.allows(_:)) else { return nil }
        var spot = parent
        spot.path.append(index)
        (spot.sheets, spot.window, spot.room) = ([], [], (nil, nil))
        spot.look.read(declarations, view: parent.view)
        guard spot.look.own.isShown || element.isNamed("clipPath", "mask", "marker") else { return nil }
        if let matrix = spot.look.own.matrix, !element.isNamed("mask", "marker") { spot.matrix.prepend(AffineTransform(matrix)) }
        func length(_ value: SvgText?, of whole: Float) -> Float? {
            value.flatMap { $0.startsNumber(at: $0.startIndex) ? $0.pixels(fontSize: spot.look.fontSize, from: 0, of: whole) : nil }
        }
        func place() -> SvgMatrix { .moved(length(element["x"], of: parent.view.x) ?? 0, length(element["y"], of: parent.view.y) ?? 0) }
        if element.isNamed("use") {
            spot.matrix.prepend(AffineTransform(place()))
            spot.room = (element["width"], element["height"])
        } else if index != 0, element.isNamed("svg", "symbol") {
            let room = SIMD2(length(parent.room.width ?? element["width"], of: parent.view.x) ?? parent.view.x, length(parent.room.height ?? element["height"], of: parent.view.y) ?? parent.view.y)
            guard room.x > 0, room.y > 0 else { return nil }
            spot.matrix.prepend(AffineTransform(place()))
            if !spot.look.own.overflows { spot.window = window(room, spot.matrix) }
            spot.view = room
            if let frame = SvgFrame(element["viewBox"]) {
                spot.matrix.prepend(AffineTransform(frame.matrix(into: room, element["preserveAspectRatio"])))
                spot.view = frame.size
            }
        } else if element.isNamed("marker"), !placeMarker(element, &spot) {
            return nil
        }
        return spot
    }

    private func children(_ spot: Spot) -> [Int] {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        if element.isNamed("use") {
            return tree.element(element.link).flatMap { !spot.path.contains($0) && (tree.elements[$0].isDrawn || tree.elements[$0].isNamed("symbol")) ? [$0] : nil } ?? []
        }
        guard element.isNamed("g", "svg", "symbol", "a", "switch", "clipPath", "mask", "marker"), canvas.allows(element.children.count) else { return [] }
        let children = element.isNamed("switch") ? element.children.first { !tree.elements[$0].isConditional && !tree.elements[$0].isNamed("foreignObject") }.map { [$0] } ?? [] : element.children
        return children.filter { tree.elements[$0].isDrawn }
    }

    private func cover(_ spot: inout Spot, _ sheet: SvgSheet?) -> Bool {
        guard let sheet else { return false }
        spot.mask = sheet
        spot.sheets.append(sheet)
        return true
    }

    private func mask(_ target: Int, _ user: Spot, isClip: Bool) -> SvgSheet? {
        guard !user.path.contains(target) else { return nil }
        var spot = Spot(look: inherited(target), matrix: user.matrix, view: user.view, isClip: isClip, path: user.path)
        guard let entered = enter(target, spot) else { return nil }
        spot = entered
        defer { spot.sheets.forEach(canvas.release) }
        if tree.elements[target][isClip ? "clipPathUnits" : "maskContentUnits"]?.isWord("objectboundingbox") == true {
            var local = user
            local.matrix = .identity
            guard let bounds = bounds(local) else { return nil }
            spot.matrix.prepend(bounds.matrix)
        }
        if isClip, let clip = tree.element(spot.look.own.clip, named: "clipPath"), !cover(&spot, mask(clip, spot, isClip: true)) { return nil }
        canvas.begin()
        for child in children(spot) { paint(child, spot) }
        return canvas.endAsMask(isAlpha: isClip || spot.look.own.isAlphaMask, inside: user.mask)
    }

    func inherited(_ index: Int) -> SvgLook {
        var path: [Int] = [], look = SvgLook()
        while let parent = tree.elements[path.last ?? index].parent { path.append(parent) }
        for parent in path.reversed() { look.read(tree.declarations(of: parent, canvas.allows(_:)) ?? [], view: .zero) }
        return look
    }

    private func bounds(_ spot: Spot) -> SvgBounds? {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        if element.isShape || element.isNamed("text") {
            let paths = element.isShape ? paths(spot) : line(spot).map { [$0.box] } ?? []
            return paths.isEmpty || !canvas.allows(paths.reduce(0) { $0 + $1.points.count }) ? nil : SvgBounds(paths: paths.map { $0.mapped { let point = spot.matrix.moved(SvgPoint(Double($0), Double($1))); return (Float(point.x), Float(point.y)) } })
        }
        return children(spot).reduce(nil) { known, child in
            guard let bounds = apart(child, { enter(child, spot).flatMap(bounds) }) else { return known }
            return known?.union(bounds) ?? bounds
        }
    }

    private func paths(_ spot: Spot) -> [SvgPath] {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        guard canvas.allows(element.cost) else { return [] }
        let attributes = element.attributes.map { (name: String(decoding: $0.name.prefix(8), as: UTF8.self), value: $0.value) }.filter { Self.geometry.contains($0.name) }
        if let paths = SvgDocument.paths(of: String(decoding: element.name, as: UTF8.self), attributes, view: spot.view, fontSize: spot.look.fontSize, limit: Self.mostMemory) { return paths }
        canvas.refuse()
        return []
    }

    private func lines(_ paths: [SvgPath], tolerance: Double, workOfAPoint: Int) -> [SvgSubpath] {
        guard tolerance.isFinite else { return [] }
        return paths.compactMap { path in
            func point(_ index: Int) -> SvgPoint { SvgPoint(Double(path.points[index]), Double(path.points[index + 1])) }
            guard canvas.allows(16) else { return nil }
            var line = SvgSubpath(point(0))
            for index in stride(from: 2, to: path.points.count, by: 6) {
                let bend = SvgBend(line.points[line.points.count - 1], point(index), point(index + 2), point(index + 4), tolerance: tolerance)
                guard canvas.allows(bend.parts * workOfAPoint) else { return nil }
                line.add(bend)
            }
            line.isClosed = path.isClosed
            return line
        }
    }

    private func strokes(_ lines: [SvgSubpath], _ look: SvgLook, tolerance: Double) -> [[SvgPoint]] {
        let outline = SvgOutline(width: Double(look.width), miterLimit: Double(look.miterLimit), cap: look.cap, join: look.join)
        return canvas.pieces(of: look.dashes.isEmpty ? lines : dashes(lines, look), outline, tolerance: tolerance) ?? []
    }

    private func dashes(_ lines: [SvgSubpath], _ look: SvgLook) -> [SvgSubpath] {
        let sizes = look.dashes, sum = sizes.reduce(0, +)
        var result: [SvgSubpath] = []
        for line in lines {
            var part = 0, left = Double(look.dashOffset).truncatingRemainder(dividingBy: sum)
            if left < 0 { left += sum }
            while left > 0, left >= sizes[part] {
                guard canvas.allows(1) else { return [] }
                left -= sizes[part]
                part = (part + 1) % sizes.count
            }
            left = sizes[part] - left
            var dash = part % 2 == 0 ? SvgSubpath(line.points[0]) : nil
            for index in 1 ..< line.points.count + (line.isClosed ? 1 : 0) {
                let end = line.points[index % line.points.count]
                var start = line.points[index - 1], rest = ((end - start) * (end - start)).sum().squareRoot()
                while left < rest {
                    guard canvas.allows(points: 1) else { return [] }
                    start += (end - start) * (left / rest)
                    rest -= left
                    if var full = dash {
                        full.add(start)
                        result.append(full)
                        dash = nil
                    } else {
                        dash = SvgSubpath(start)
                    }
                    part = (part + 1) % sizes.count
                    left = sizes[part]
                }
                left -= rest
                dash?.add(end, isInsideCurve: index < line.points.count && line.isInsideCurve[index])
            }
            if let dash { result.append(dash) }
        }
        return result
    }

    private func shade(_ paint: SvgPaint, opacity: Float, _ spot: Spot, _ paths: [SvgPath]) -> SvgShade? {
        guard canvas.allows((paint.server?.count ?? 0) / 4) else { return nil }
        if case let .context(isStroke) = paint.ink, let (user, paths) = spot.user.last { return (isStroke ? user.look.stroke : user.look.fill).flatMap { shade($0, opacity: opacity, user, paths) } }
        let plain = paint.tint(spot.look.color).map { SvgShade.tint($0, opacity: opacity) }
        guard let target = tree.element(paint.server, named: "linearGradient", "radialGradient") else { return plain }
        var chain = [target]
        while chain.count < Self.depth, let next = tree.element(tree.elements[chain[chain.count - 1]].link, named: "linearGradient", "radialGradient"), !chain.contains(next) { chain.append(next) }
        guard canvas.allows(chain.reduce(0) { $0 + tree.elements[$1].cost }) else { return nil }
        func value(_ name: String) -> SvgText? { chain.lazy.compactMap { tree.elements[$0][name] }.first }
        var stops = stops(chain)
        guard let last = stops.last else { return nil }
        let isBox = value("gradientUnits")?.isWord("userspaceonuse") != true, view = isBox ? SIMD2(1, 1) : spot.view, diagonal = ((view * view).sum() / 2).squareRoot()
        var matrix = value("gradientTransform").map { AffineTransform(SvgMatrix($0)) } ?? .identity
        if isBox {
            let bounds = SvgBounds(paths: paths)
            guard bounds.right > bounds.left, bounds.bottom > bounds.top else { return plain }
            matrix.append(bounds.matrix)
        }
        matrix.append(spot.matrix)
        func length(_ name: String, _ standard: Float, of whole: Float) -> Double {
            guard let value = value(name), value.startsNumber(at: value.startIndex) else { return Double(standard * whole) }
            return Double(value.pixels(fontSize: spot.look.fontSize, from: 0, of: whole))
        }
        let spread: SvgRamp.Spread = value("spreadMethod").map { $0.isWord("reflect") ? .reflect : $0.isWord("repeat") ? .again : .pad } ?? .pad
        let shape: SvgRamp.Shape, isFlat: Bool
        if tree.elements[target].isNamed("linearGradient") {
            let from = SvgPoint(length("x1", 0, of: view.x), length("y1", 0, of: view.y)), to = SvgPoint(length("x2", 1, of: view.x), length("y2", 0, of: view.y))
            (shape, isFlat) = (.linear(from: from, to: to), from == to)
        } else {
            let center = SvgPoint(length("cx", 0.5, of: view.x), length("cy", 0.5, of: view.y)), radius = length("r", 0.5, of: diagonal)
            let focus = SvgPoint(value("fx") == nil ? center.x : length("fx", 0, of: view.x), value("fy") == nil ? center.y : length("fy", 0, of: view.y))
            guard radius >= 0 else { return nil }
            let focusRadius = max(0, length("fr", 0, of: diagonal)), isEdge = focus == center && focusRadius == radius && spread == .pad
            if isEdge { stops = [(0, stops[0].tint), (1, stops[0].tint), (1, last.tint)] }
            (shape, isFlat) = (.radial(center: center, radius: radius, focus: focus, focusRadius: isEdge ? 0 : focusRadius), radius == 0)
        }
        if isFlat || stops.count == 1 { return .tint(last.tint, opacity: opacity) }
        return SvgRamp(shape, stops, spread, opacity: opacity, matrix: matrix).map(SvgShade.ramp)
    }

    private func stops(_ chain: [Int]) -> [SvgRamp.Stop] {
        guard canvas.allows(chain.reduce(0) { $0 + tree.elements[$1].children.count }), let owner = chain.first(where: { tree.elements[$0].children.contains { tree.elements[$0].isNamed("stop") } }) else { return [] }
        var base = inherited(owner), result: [SvgRamp.Stop] = []
        base.read(tree.declarations(of: owner, canvas.allows(_:)) ?? [], view: .zero)
        for child in tree.elements[owner].children where tree.elements[child].isNamed("stop") {
            guard canvas.allows(16), let declarations = tree.declarations(of: child, canvas.allows(_:)) else { return [] }
            var look = base
            look.read(declarations, view: .zero)
            let tint = look.own.stopColor.tint(look.color) ?? .zero
            result.append((max(result.last?.offset ?? 0, Double(tree.elements[child]["offset"]?.fraction ?? 0)), SvgTint(tint.x, tint.y, tint.z, tint.w * look.own.stopOpacity)))
        }
        return result
    }
}

private extension SvgBounds {
    var matrix: AffineTransform { AffineTransform(m11: CGFloat(right - left), m12: 0, m21: 0, m22: CGFloat(bottom - top), tX: CGFloat(left), tY: CGFloat(top)) }
}
