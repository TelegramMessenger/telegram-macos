import Foundation
import PathRaster
import TelegramRust

private final class SvgRustColorHandle {
    let id: UInt64

    init(_ id: UInt64) { self.id = id }

    deinit { _ = loom_bridge_free(id) }
}

public struct SvgColorPicture {
    private static let mostBytes = 1 << 23, mostSide: Float = 8192

    public let size: CGSize
    private let rust: SvgRustColorHandle?, data: [UInt8]
    private let tree: SvgTree?, frame: SvgFrame?, fonts: SvgFonts, reader: SvgPictureReader?

    public init?(_ data: Data, fonts: @escaping SvgFonts = { _ in [] }, reader: SvgPictureReader? = nil) {
        guard data.count <= Self.mostBytes else { return nil }
        let bytes = [UInt8](data)
        let opened = telegram_svg_color_open(0, bytes, bytes.count)
        guard let object = opened.object else { return nil }
        if opened.length != 0 {
            var dims = [UInt8](repeating: 0, count: 8)
            guard telegram_svg_color_size(object, [], 0, &dims, dims.count) == TELEGRAM_RUST_DONE else {
                _ = loom_bridge_free(object)
                return nil
            }
            let width = SvgBytes.f32(dims, 0), height = SvgBytes.f32(dims, 4)
            (self.rust, self.data, self.tree, self.frame, self.fonts, self.reader) = (SvgRustColorHandle(object), bytes, nil, nil, fonts, reader)
            size = CGSize(width: CGFloat(width), height: CGFloat(height))
            return
        }
        _ = loom_bridge_free(object)
        guard let tree = SvgTree(bytes) else { return nil }
        let root = tree.elements[0]
        func side(_ name: String) -> Float? {
            guard let value = root[name], value.startsNumber(at: value.startIndex), value.last != UInt8(ascii: "%") else { return nil }
            return value.pixels(fontSize: 16, from: 0, of: 0)
        }
        var frame = SvgFrame(root["viewBox"]), size = SIMD2(side("width") ?? 0, side("height") ?? 0)
        func measured(hasPictures: Bool) -> SvgFrame? {
            guard let canvas = SvgRasterCanvas(size: CGSize(width: 1, height: 1), scale: 1) else { return nil }
            canvas.store.reader = reader
            let bounds = SvgPainter(tree, canvas, SvgTypeCase(fonts), hasPictures: hasPictures).bounds(size)
            return canvas.image() == nil ? nil : bounds.map { SvgFrame($0, size) }
        }
        if frame == nil, size.x <= 0 || size.y <= 0 {
            let whole = tree.elements.contains(where: \.isPicture) ? measured(hasPictures: true) : nil
            frame = whole.flatMap { $0.size.max() <= Self.mostSide ? $0 : nil } ?? measured(hasPictures: false) ?? whole
            guard frame != nil else { return nil }
        }
        if let frame {
            let ratio = frame.size.x / frame.size.y
            if size.x <= 0, size.y <= 0 { size = frame.size }
            if size.x <= 0 { size.x = size.y * ratio }
            if size.y <= 0 { size.y = size.x / ratio }
        }
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return nil }
        (self.rust, self.data, self.tree, self.frame, self.fonts, self.reader, self.size) = (nil, bytes, tree, frame, fonts, reader, CGSize(width: CGFloat(size.x), height: CGFloat(size.y)))
    }

    public func image(scale: CGFloat) -> SvgRasterImage? {
        if let rust {
            var input = [UInt8]()
            input.reserveCapacity(24)
            SvgBytes.appendU64(&input, Double(scale).bitPattern)
            SvgBytes.appendU64(&input, UInt64(1 << 24))
            SvgBytes.appendU64(&input, UInt64(1 << 28))
            guard let raw = telegram_svg_color_image(rust.id, input, input.count).bytes, let tag = raw.first else { return nil }
            if tag == 1, raw.count >= 9 {
                let width = Int(SvgBytes.u32(raw, 1)), height = Int(SvgBytes.u32(raw, 5))
                let pixels = Array(raw.dropFirst(9))
                guard pixels.count == width * height * 4 else { return nil }
                return SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
            }
            if tag != 3 { return nil }
        }
        return SvgRasterCanvas(size: size, scale: scale).flatMap { image(on: $0, scale: scale) }
    }

    func image(on canvas: SvgRasterCanvas, scale: CGFloat) -> SvgRasterImage? {
        guard let tree = tree ?? SvgTree(data) else { return nil }
        let frame = self.frame ?? SvgFrame(tree.elements[0]["viewBox"])
        canvas.store.reader = reader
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

    init(size: SIMD2<Float>) { (origin, self.size) = (.zero, size) }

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
        private var looks: [SvgLook]
        var look: SvgLook {
            _read { yield looks[0] }
            _modify { yield &looks[0] }
        }
        var matrix: AffineTransform
        var view: SIMD2<Float>
        var room: (width: SvgText?, height: SvgText?) = (nil, nil), window: [SvgPoint] = []
        var opacity: Float = 1, isMasked = false, isClip = false
        var mask: SvgSheet?, sheets: [SvgSheet] = []
        var path: [Int] = [], user: User?

        init(look: SvgLook = SvgLook(), matrix: AffineTransform, view: SIMD2<Float>, opacity: Float = 1, isMasked: Bool = false, isClip: Bool = false, mask: SvgSheet? = nil, path: [Int] = []) {
            (looks, self.matrix, self.view, self.opacity) = ([look], matrix, view, opacity)
            (self.isMasked, self.isClip, self.mask, self.path) = (isMasked, isClip, mask, path)
        }
    }

    final class User {
        let spot: Spot, paths: [SvgPath], lines: [PathLine], isText: Bool

        init(_ spot: Spot, _ paths: [SvgPath], _ lines: [PathLine] = [], isText: Bool = false) { (self.spot, self.paths, self.lines, self.isText) = (spot, paths, lines, isText) }
    }

    typealias Ink = (paint: SvgPaint, opacity: Float, isStroke: Bool)

    struct Content {
        var inks: [Ink] = [], hasMarkers = false, isPicture = false, line: SvgLine?
        var count: Int { hasMarkers || line != nil ? 2 : isPicture ? 1 : inks.count }
    }

    static let depth = 64
    private static let tolerance = 0.04, mostMemory = 1 << 27
    private static let geometry: Set = ["d", "x", "y", "width", "height", "rx", "ry", "cx", "cy", "r", "x1", "y1", "x2", "y2", "points"]
    private static let white = SvgPaint(SvgTint(repeating: 1))

    let tree: SvgTree, canvas: SvgRasterCanvas, type: SvgTypeCase, hasPictures: Bool

    init(_ tree: SvgTree, _ canvas: SvgRasterCanvas, _ type: SvgTypeCase, hasPictures: Bool = true) { (self.tree, self.canvas, self.type, self.hasPictures) = (tree, canvas, type, hasPictures) }

    init(_ tree: SvgTree, _ canvas: SvgRasterCanvas, _ fonts: @escaping SvgFonts) { self.init(tree, canvas, SvgTypeCase(fonts)) }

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
    private func apart<Result>(_ index: Int, _ draw: () -> Result?) -> Result? {
        let element = tree.elements[index]
        return element.isPicture ? canvas.attempt(draw) : element.isNamed("text") ? canvas.aside(draw) : draw()
    }

    final class Part {
        var spot: Spot, children: [Int] = [], content: Content?
        var count = 0, needsEffects = false, isLayer = false, isExtra = false, opacity: Float = 1, mask: SvgSheet?, blend = SvgBlend.normal, filter: SvgText?

        init(_ spot: Spot) { self.spot = spot }
    }

    private func draw(_ index: Int, _ parent: Spot) {
        guard let part = part(index, parent) else { return }
        fill(part, index)
        if part.count > 0 { draw(part) } else if part.needsEffects { canvas.attempt { draw(part) } }
        release(part)
    }

    private func draw(_ part: Part) {
        guard part.spot.opacity > 0, cut(part) else { return }
        begin(part)
        if !filtered(part) { paintAll(part) }
        if part.isLayer || part.isExtra { canvas.end(opacity: part.opacity, inside: part.mask, part.blend, isExtra: part.isExtra) }
    }

    func part(_ index: Int, _ parent: Spot) -> Part? { enter(index, parent).map(Part.init) }

    private func release(_ part: Part) { part.spot.sheets.forEach(canvas.release) }

    private func fill(_ part: Part, _ index: Int) {
        part.children = children(part.spot)
        if part.children.isEmpty { part.content = content(tree.elements[index], part.spot) }
        part.count = part.content?.count ?? part.children.count { !tree.elements[$0].isPicture }
        guard !part.spot.isClip else { return }
        let own = part.spot.look.own
        (part.spot.opacity, part.blend, part.filter) = (part.spot.opacity * own.opacity, own.blend, own.filter)
        part.needsEffects = !part.children.isEmpty || own.filter != nil && !tree.elements[index].isNamed("text")
    }

    private func begin(_ part: Part) {
        let isFaded = part.spot.opacity < 1 || part.spot.isMasked
        (part.opacity, part.mask, part.isLayer) = (part.spot.opacity, part.spot.mask, part.count > 1 && isFaded)
        if part.isLayer {
            canvas.begin()
        } else {
            let own = part.spot.look.own, holdsBlends = tree.hasBlends && !part.children.isEmpty && (isFaded || own.clipShape != nil || clip(part) != nil)
            let needsLayer = !part.spot.isClip && (part.blend != .normal || own.isIsolated || holdsBlends || isFaded && part.children.count > 1)
            part.isExtra = needsLayer && canvas.attempt(canvas.begin) != nil
            guard part.isExtra else { return }
        }
        (part.spot.opacity, part.spot.mask, part.spot.isMasked) = (1, nil, false)
    }

    private func content(_ element: SvgTree.Element, _ spot: Spot) -> Content? {
        guard !element.isNamed("text") else { return line(spot).map { Content(line: $0) } }
        guard spot.look.isVisible else { return nil }
        if element.isPicture { return spot.isClip ? nil : Content(isPicture: true) }
        guard element.isShape else { return nil }
        return Content(inks: inks(spot.look, isClip: spot.isClip), hasMarkers: !spot.isClip && !spot.look.markers.isEmpty)
    }

    private func cut(_ part: Part) -> Bool {
        guard part.filter != nil || cutWindow(part) else { return false }
        if let clip = clip(part), !cover(part, mask(clip, part.spot, isClip: true)) { return false }
        if let shape = part.spot.look.own.clipShape { _ = cover(part, canvas.attempt { sheet(shape, part.spot) }) }
        guard !part.spot.isClip, let mask = tree.element(part.spot.look.own.mask, named: "mask") else { return true }
        part.spot.isMasked = true
        return cover(part, self.mask(mask, part.spot, isClip: false))
    }

    private func clip(_ part: Part) -> Int? { tree.element(part.spot.look.own.clip, named: "clipPath") }

    private func cutWindow(_ part: Part) -> Bool {
        guard !part.spot.window.isEmpty else { return true }
        let sheet = (part.filter == nil ? nil : canvas.attempt { window(part.spot) }) ?? window(part.spot)
        part.spot.window = []
        return cover(part, sheet)
    }

    private func window(_ spot: Spot) -> SvgSheet? { sheet([spot.window], isEvenOdd: false, inside: spot.mask) }

    private func sheet(_ polygons: [[SvgPoint]], isEvenOdd: Bool, inside mask: SvgSheet?) -> SvgSheet? {
        canvas.begin()
        canvas.paint(polygons, isEvenOdd: isEvenOdd, .solid(SIMD4(repeating: 1)))
        return canvas.endAsMask(isAlpha: true, inside: mask)
    }

    private func sheet(_ shape: SvgText, _ spot: Spot) -> SvgSheet? {
        guard shape.reference == nil, canvas.allows(shape.count), var box = box(spot) else { return nil }
        let element = tree.elements[spot.path[spot.path.count - 1]]
        if element.isShape || element.isNamed("text"), let stroke = spot.look.stroke, !stroke.isNone { box = box.grown(Double(spot.look.width) / (element.isShape ? 2 : 1)) }
        guard let shape = SvgClipShape(shape, box, fontSize: spot.look.fontSize), let paths = SvgDocument.paths(of: shape.name, shape.attributes, view: spot.view, fontSize: spot.look.fontSize, limit: Self.mostMemory) else { return nil }
        return sheet(lines(paths, tolerance: Self.tolerance / spot.matrix.scale, workOfAPoint: 16).map { $0.points.map(spot.matrix.moved) }, isEvenOdd: shape.isEvenOdd, inside: spot.mask)
    }

    func paintAll(_ part: Part) {
        guard cutWindow(part) else { return }
        for child in part.children { paint(child, part.spot) }
        if part.content != nil { paint(part) }
    }

    private func paint(_ part: Part) {
        if part.content?.isPicture == true { return paintPicture(part.spot) }
        if part.content?.line != nil { return paintLetters(part) }
        guard let inks = part.content?.inks, !inks.isEmpty else {
            if part.content?.hasMarkers == true { canvas.aside { paintMarkers(part.spot, self.paths(part.spot)) } }
            return
        }
        let paths = paths(part.spot)
        paint(inks, paths, part.spot)
        if part.content?.hasMarkers == true { canvas.aside { paintMarkers(part.spot, paths) } }
    }

    private func paintLetters(_ part: Part) {
        guard let line = part.content?.line else { return }
        var run = part.spot, next = 0
        while next < line.letters.count, hasRoom {
            run.look = line.looks[line.letters[next].look]
            if !run.isClip { run.opacity = part.spot.opacity * line.fades[line.letters[next].look] }
            paint(inks(run.look, isClip: run.isClip), paths(of: line, from: &next, run.matrix), run, box: line.box)
        }
    }

    private func inks(_ look: SvgLook, isClip: Bool) -> [Ink] {
        if isClip { return [(Self.white, 1, false)] }
        let fill = (look.fill, look.fillOpacity, false), stroke = look.width > 0 ? look.stroke.map { ($0, look.strokeOpacity, true) } : nil
        return (look.strokesFirst ? [stroke, fill] : [fill, stroke]).compactMap { $0 }.filter { !$0.0.isNone }
    }

    private func paint(_ inks: [Ink], _ paths: [SvgPath], _ spot: Spot, box: SvgPath? = nil) {
        let user = user(paths, spot, box)
        for ink in inks where canvas.attempt({ pattern(ink.paint, user).flatMap { paint(ink, $0, user) } }) == nil { paint(ink, user) }
    }

    private func user(_ paths: [SvgPath], _ spot: Spot, _ box: SvgPath?) -> User {
        User(spot, box.map { [$0] } ?? paths, lines(paths, tolerance: Self.tolerance / spot.matrix.scale, workOfAPoint: box == nil ? 16 : 2), isText: box != nil)
    }

    private func paint(_ ink: Ink, _ tile: SvgPlacedTile, _ user: User) -> Void? {
        tile.shade(opacity: ink.opacity * user.spot.opacity).map { paint(ink, $0, user) }
    }

    private func paint(_ ink: Ink, _ user: User) {
        guard let (paint, owner) = source(ink.paint, user), let shade = shade(paint, opacity: ink.opacity * user.spot.opacity, owner.spot, owner.paths) else { return }
        self.paint(ink, shade, user)
    }

    private func paint(_ ink: Ink, _ shade: SvgShade, _ user: User) {
        let spot = user.spot, look = spot.look
        var polygons = ink.isStroke ? strokes(user.lines, look, tolerance: Self.tolerance / spot.matrix.scale) : user.lines.map(\.points)
        for index in polygons.indices { for corner in polygons[index].indices { polygons[index][corner] = spot.matrix.moved(polygons[index][corner]) } }
        canvas.paint(polygons, isEvenOdd: !ink.isStroke && !user.isText && (spot.isClip ? look.clipsEvenOdd : look.isEvenOdd), shade, inside: spot.mask)
    }

    func source(_ paint: SvgPaint, _ user: User) -> (SvgPaint, User)? {
        var (paint, user) = (paint, user)
        while case let .context(isStroke) = paint.ink, let outer = user.spot.user {
            guard let next = isStroke ? outer.spot.look.stroke : outer.spot.look.fill else { return nil }
            (paint, user) = (next, outer)
        }
        return (paint, user)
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
        guard spot.look.own.isShown || element.isNamed("clipPath", "mask", "marker", "pattern") else { return nil }
        if let matrix = spot.look.own.matrix, !element.isNamed("mask", "marker", "pattern") { spot.matrix.prepend(AffineTransform(matrix)) }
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

    func children(_ spot: Spot) -> [Int] {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        if element.isNamed("use") {
            return tree.element(element.link).flatMap { !spot.path.contains($0) && (tree.elements[$0].isDrawn || tree.elements[$0].isNamed("symbol")) ? [$0] : nil } ?? []
        }
        guard element.isNamed("g", "svg", "symbol", "a", "switch", "clipPath", "mask", "marker", "pattern"), canvas.allows(element.children.count) else { return [] }
        let children = element.isNamed("switch") ? element.children.first { !tree.elements[$0].isConditional && !tree.elements[$0].isNamed("foreignObject") }.map { [$0] } ?? [] : element.children
        return children.filter { tree.elements[$0].isDrawn }
    }

    private func cover(_ part: Part, _ sheet: SvgSheet?) -> Bool {
        guard let sheet else { return false }
        part.spot.mask = sheet
        part.spot.sheets.append(sheet)
        return true
    }

    private func mask(_ target: Int, _ user: Spot, isClip: Bool) -> SvgSheet? {
        guard !user.path.contains(target), let part = part(target, spot(target, user, isClip: isClip)) else { return nil }
        defer { release(part) }
        guard fit(part, target, user) else { return nil }
        if isClip, let clip = clip(part), !cover(part, mask(clip, part.spot, isClip: true)) { return nil }
        guard isClip || cutRegion(part, target, user) else { return nil }
        canvas.begin()
        for child in children(part.spot) { paint(child, part.spot) }
        return canvas.endAsMask(isAlpha: isClip || part.spot.look.own.isAlphaMask, inside: user.mask)
    }

    private func cutRegion(_ part: Part, _ target: Int, _ user: Spot) -> Bool {
        canvas.attempt {
            guard let region = region(of: target, user) else { return false }
            return canvas.isCovered(by: region) || cover(part, sheet([region], isEvenOdd: false, inside: part.spot.mask))
        } ?? true
    }

    private func spot(_ target: Int, _ user: Spot, isClip: Bool) -> Spot { Spot(look: inherited(target), matrix: user.matrix, view: user.view, isClip: isClip, path: user.path) }

    private func fit(_ part: Part, _ target: Int, _ user: Spot) -> Bool {
        guard tree.elements[target][part.spot.isClip ? "clipPathUnits" : "maskContentUnits"]?.isWord("objectboundingbox") == true else { return true }
        var local = user
        local.matrix = .identity
        guard let bounds = bounds(local) else { return false }
        part.spot.matrix.prepend(bounds.matrix)
        return true
    }

    func inherited(_ index: Int) -> SvgLook {
        var path: [Int] = [], look = SvgLook()
        while let parent = tree.elements[path.last ?? index].parent { path.append(parent) }
        for parent in path.reversed() { look.read(tree.declarations(of: parent, canvas.allows(_:)) ?? [], view: .zero) }
        return look
    }

    func bounds(_ spot: Spot) -> SvgBounds? { bounds(Part(spot)) }

    private func bounds(_ part: Part) -> SvgBounds? {
        if isLeaf(part) { return boundsOfPaths(part.spot) }
        var known: SvgBounds?
        for child in children(part.spot) {
            guard let bounds = apart(child, { self.part(child, part.spot).flatMap(bounds) }) else { continue }
            known = known?.union(bounds) ?? bounds
        }
        return known
    }

    private func isLeaf(_ part: Part) -> Bool {
        let element = tree.elements[part.spot.path[part.spot.path.count - 1]]
        return element.isShape || element.isPicture || element.isNamed("text")
    }

    private func boundsOfPaths(_ spot: Spot) -> SvgBounds? {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        if element.isPicture { return hasPictures ? pictureRect(spot).map { SvgBounds($0.corners.map(spot.matrix.moved)) } : nil }
        let paths = element.isShape ? paths(spot) : line(spot).map { [$0.box] } ?? []
        return paths.isEmpty || !canvas.allows(paths.reduce(0) { $0 + $1.points.count }) ? nil : SvgBounds(paths: paths.map { $0.mapped { let point = spot.matrix.moved(SvgPoint(Double($0), Double($1))); return (Float(point.x), Float(point.y)) } })
    }

    private func paths(_ spot: Spot) -> [SvgPath] {
        let element = tree.elements[spot.path[spot.path.count - 1]]
        guard canvas.allows(element.cost) else { return [] }
        let attributes = element.attributes.map { (name: String(decoding: $0.name.prefix(8), as: UTF8.self), value: $0.value) }.filter { Self.geometry.contains($0.name) }
        if let paths = SvgDocument.paths(of: String(decoding: element.name, as: UTF8.self), attributes, view: spot.view, fontSize: spot.look.fontSize, limit: Self.mostMemory) { return paths }
        canvas.refuse()
        return []
    }

    private func lines(_ paths: [SvgPath], tolerance: Double, workOfAPoint: Int) -> [PathLine] {
        guard tolerance.isFinite else { return [] }
        return paths.compactMap { path in
            func point(_ index: Int) -> SvgPoint { SvgPoint(Double(path.points[index]), Double(path.points[index + 1])) }
            guard canvas.allows(lines: 16) else { return nil }
            var line = PathLine(point(0))
            for index in stride(from: 2, to: path.points.count, by: 6) {
                let bend = PathBend(line.points[line.points.count - 1], point(index), point(index + 2), point(index + 4), tolerance: tolerance)
                guard canvas.allows(lines: bend.parts * workOfAPoint) else { return nil }
                line.add(bend)
            }
            line.isClosed = path.isClosed
            return line
        }
    }

    private func strokes(_ lines: [PathLine], _ look: SvgLook, tolerance: Double) -> [[SvgPoint]] {
        let outline = PathStroke(width: Double(look.width), miterLimit: Double(look.miterLimit), cap: look.cap, join: look.join)
        return canvas.pieces(of: look.dashes.isEmpty ? lines : dashes(lines, look), outline, tolerance: tolerance) ?? []
    }

    private func dashes(_ lines: [PathLine], _ look: SvgLook) -> [PathLine] {
        let sizes = look.dashes, sum = sizes.reduce(0, +)
        var result: [PathLine] = []
        for line in lines {
            var part = 0, left = Double(look.dashOffset).truncatingRemainder(dividingBy: sum)
            if left < 0 { left += sum }
            while left > 0, left >= sizes[part] {
                guard canvas.allows(1) else { return [] }
                left -= sizes[part]
                part = (part + 1) % sizes.count
            }
            left = sizes[part] - left
            var dash = part % 2 == 0 ? PathLine(line.points[0]) : nil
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
                        dash = PathLine(start)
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

extension SvgBounds {
    init(_ corners: [SvgPoint]) {
        func pair(_ point: SvgPoint) -> [Float] { [Float(point.x), Float(point.y)] }
        self.init(paths: [SvgPath(points: pair(corners[0]) + corners.indices.dropFirst().flatMap { pair(corners[$0 - 1]) + pair(corners[$0]) + pair(corners[$0]) }, isClosed: true)])
    }

    var rect: SvgRect { SvgRect(low: SvgPoint(Double(left), Double(top)), high: SvgPoint(Double(right), Double(bottom))) }

    var matrix: AffineTransform { AffineTransform(m11: CGFloat(right - left), m12: 0, m21: 0, m22: CGFloat(bottom - top), tX: CGFloat(left), tY: CGFloat(top)) }
}

extension SvgPainter {
    private static let mostLetters = 1 << 17, lettersOfARun = 256, workOfASpan = 64
    private static let shaped: [ClosedRange<UInt32>] = [0x590 ... 0x109F, 0x1780 ... 0x18AF, 0x1900 ... 0x1CFF, 0x202A ... 0x202E, 0x2066 ... 0x2069, 0xA800 ... 0xA82F, 0xA840 ... 0xA95F, 0xA980 ... 0xABFF, 0xFB1D ... 0xFDFF, 0xFE70 ... 0xFEFE, 0x10800 ... 0x11FFF, 0x1E800 ... 0x1EFFF]

    func line(_ spot: Spot) -> SvgLine? {
        var line = SvgLine()
        guard hasRoom, let root = spot.path.last else { return nil }
        gather(root, spot, into: &line)
        if let last = line.letters.last, last.scalar == " ", !line.looks[last.look].letters.keepsSpaces { line.letters.removeLast() }
        guard !line.letters.isEmpty, !line.isLeftOut else { return nil }
        shape(&line)
        place(&line)
        return line.box.points.isEmpty ? nil : line
    }

    private struct Span {
        let index: Int, look: Int, start: Int, rise: Float, alignment: SvgLetterLook.Baseline?
        var next = 0
    }

    private func gather(_ root: Int, _ spot: Spot, into line: inout SvgLine) {
        var open = [span(root, spot.look, fade: 1, in: nil, depth: spot.path.count, into: &line)].compactMap { $0 }
        while let outer = open.last {
            let children = tree.elements[outer.index].children
            guard outer.next < children.count, !line.isLeftOut else {
                place(outer, spot, into: &line)
                open.removeLast()
                continue
            }
            open[open.count - 1].next += 1
            let child = children[outer.next]
            if let text = tree.elements[child].text {
                add(text, outer.look, into: &line)
            } else if tree.elements[child].isNamed("tspan", "a") {
                guard let declarations = tree.declarations(of: child, canvas.allows(_:)) else { return }
                var look = line.looks[outer.look]
                look.read(declarations, view: spot.view)
                if look.own.isShown, let inner = span(child, look, fade: line.fades[outer.look] * look.own.opacity, in: outer, depth: spot.path.count + open.count, into: &line) { open.append(inner) }
            }
        }
    }

    private func span(_ index: Int, _ look: SvgLook, fade: Float, in outer: Span?, depth: Int, into line: inout SvgLine) -> Span? {
        guard depth < Self.depth, !look.letters.isVertical, canvas.allows(Self.workOfASpan + tree.elements[index].children.count) else {
            line.isLeftOut = true
            return nil
        }
        let alignment = look.letters.alignment ?? outer?.alignment, font = type.fonts(look.letters.style).first.map { type.fonts[$0] }
        let rise = (outer?.rise ?? 0) + (font.map { look.letters.rise($0, size: look.fontSize) } ?? 0)
        line.looks.append(look)
        line.fades.append(fade)
        line.drops.append((font.map { (alignment ?? look.letters.baseline).drop($0) } ?? 0) * look.fontSize - rise)
        return Span(index: index, look: line.looks.count - 1, start: line.letters.count, rise: rise, alignment: alignment)
    }

    private func place(_ span: Span, _ spot: Spot, into line: inout SvgLine) {
        let element = tree.elements[span.index], start = span.start, size = line.looks[span.look].fontSize, letters = start ..< line.letters.count
        func list(_ name: String, of whole: Float) -> [Float] {
            guard let value = element[name], canvas.allows(value.count / 4), !letters.isEmpty else { return [] }
            return value.split(maxSplits: letters.count) { svgIsSpace($0) || $0 == UInt8(ascii: ",") }.prefix(letters.count).prefix { $0.startsNumber(at: $0.startIndex) }.map { $0.pixels(fontSize: size, from: 0, of: whole) }
        }
        for (axis, names) in [("x", "dx"), ("y", "dy")].enumerated() {
            for (letter, value) in zip(letters, list(names.0, of: spot.view[axis])) where line.letters[letter].place[axis].isNaN { line.letters[letter].place[axis] = value }
            for (letter, value) in zip(letters, list(names.1, of: spot.view[axis])) where line.letters[letter].move[axis] == 0 { line.letters[letter].move[axis] = value }
        }
        let turns = list("rotate", of: 0)
        if let last = turns.last { for letter in letters where line.letters[letter].turn.isNaN { line.letters[letter].turn = letter - start < turns.count ? turns[letter - start] : last } }
        if let size = list("textLength", of: spot.view.x).first, size >= 0 { line.lengths.append((letters, size, element["lengthAdjust"]?.isWord("spacingandglyphs") == true)) }
    }

    private func add(_ text: SvgText, _ look: Int, into line: inout SvgLine) {
        guard canvas.allows(1 + text.count / 16) else { return }
        let keepsSpaces = line.looks[look].letters.keepsSpaces
        for scalar in String(decoding: text, as: UTF8.self).unicodeScalars {
            let isSpace = [32, 9, 10, 13].contains(scalar.value)
            if isSpace, !keepsSpaces, line.isAfterSpace { continue }
            guard line.letters.count < Self.mostLetters, canvas.allows(16), !Self.shaped.contains(where: { $0.contains(scalar.value) }) else {
                line.isLeftOut = true
                return
            }
            line.letters.append(SvgLetter(scalar: isSpace ? " " : scalar, look: look))
            line.isAfterSpace = isSpace && !keepsSpaces
        }
    }

    private func shape(_ line: inout SvgLine) {
        var last = 0
        for index in line.letters.indices {
            let letter = line.letters[index], look = line.looks[letter.look]
            if letter.scalar.properties.isDefaultIgnorableCodePoint { continue }
            if index > 0, letter.isMark, line.letters[last].glyph >= 0 {
                let base = line.letters[last].scalar, whole = String(String.UnicodeScalarView([base, letter.scalar])).precomposedStringWithCanonicalMapping.unicodeScalars
                if whole.count == 1, let first = whole.first, let found = type.font(look.letters.style, with: first) {
                    line.letters[last].scalar = first
                    (line.letters[last].font, line.letters[last].glyph) = found
                    continue
                }
            }
            if let found = type.font(look.letters.style, with: letter.scalar) {
                (line.letters[index].font, line.letters[index].glyph) = found
                line.letters[index].advance = type.fonts[found.font].advance(of: found.glyph) * look.fontSize
            } else {
                line.letters[index].advance = (letter.isMark ? 0 : letter.scalar.properties.isWhitespace ? 0.25 : 1) * look.fontSize
            }
            if !letter.isMark { last = index }
        }
        for index in line.letters.indices {
            let letter = line.letters[index], look = line.looks[letter.look]
            if letter.advance > 0 { line.letters[index].advance += look.letters.spacing + (letter.scalar == " " || letter.scalar == "\u{A0}" ? look.letters.wordSpacing : 0) }
            guard index + 1 < line.letters.count, letter.glyph >= 0 else { continue }
            let next = line.letters[index + 1]
            if next.font == letter.font, next.place.x.isNaN, line.looks[next.look].fontSize == look.fontSize { line.letters[index].advance += type.fonts[letter.font].kerning(letter.glyph, next.glyph) * look.fontSize }
        }
        for (range, size, scales) in line.lengths where canvas.allows(range.count) {
            let letters = range.clamped(to: line.letters.indices)
            let natural = letters.reduce(0) { $0 + line.letters[$1].advance + ($1 > letters.lowerBound ? line.letters[$1].move.x : 0) }
            guard natural > 0 else { continue }
            for index in letters {
                if scales {
                    line.letters[index].advance *= size / natural
                    line.letters[index].stretch *= size / natural
                } else if letters.count > 1 {
                    line.letters[index].gap += (size - natural) / Float(letters.count - 1)
                }
            }
        }
    }

    private func place(_ line: inout SvgLine) {
        var pen = SIMD2<Float>.zero, start = 0, low: Float = .infinity, high: Float = -.infinity
        func anchor(before end: Int) {
            guard start < end else { return }
            let letters = line.looks[line.letters[start].look].letters, anchor = letters.isRightToLeft ? 1 - letters.anchor : letters.anchor
            let shift = line.letters[start].place.x - low - (high - low) * anchor
            if shift != 0, shift.isFinite { for index in start ..< end { line.letters[index].place.x += shift } }
            (start, low, high) = (end, .infinity, -.infinity)
        }
        for index in line.letters.indices {
            let letter = line.letters[index]
            if !letter.place.x.isNaN || !letter.place.y.isNaN { anchor(before: index) }
            for axis in 0 ... 1 where !letter.place[axis].isNaN { pen[axis] = letter.place[axis] }
            pen += letter.move
            line.letters[index].place = pen
            pen.x += letter.advance
            (low, high) = (min(low, line.letters[index].place.x, pen.x), max(high, line.letters[index].place.x, pen.x))
            pen.x += letter.gap
        }
        anchor(before: line.letters.count)
        frame(&line)
    }

    private func frame(_ line: inout SvgLine) {
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        for index in line.letters.indices {
            line.letters[index].place.y += line.drops[line.letters[index].look]
            let letter = line.letters[index], size = line.looks[letter.look].fontSize
            guard letter.font >= 0, letter.place.x.isFinite, letter.place.y.isFinite, size > 0 else {
                line.letters[index].font = -1
                continue
            }
            let font = type.fonts[letter.font]
            for corner in [SIMD2(0, -font.ascent * size), SIMD2(letter.advance, font.descent * size)] {
                low = pointwiseMin(low, letter.place + corner)
                high = pointwiseMax(high, letter.place + corner)
            }
        }
        guard low.x <= high.x else { return }
        let corners = [low, low, SIMD2(high.x, low.y), SIMD2(high.x, low.y), SIMD2(high.x, low.y), high, high, high, SIMD2(low.x, high.y), SIMD2(low.x, high.y)]
        line.box = SvgPath(points: corners.flatMap { [$0.x, $0.y] }, isClosed: true)
    }

    func paths(of line: SvgLine, from next: inout Int, _ matrix: AffineTransform) -> [SvgPath] {
        let own = line.letters[next].look, look = line.looks[own], size = look.fontSize, reach = SIMD2<Float>(repeating: 2 * size + 2 * look.width * look.miterLimit)
        var paths: [SvgPath] = [], count = 0
        while next < line.letters.count, line.letters[next].look == own, count < Self.lettersOfARun {
            let letter = line.letters[next], place = letter.place, end = place + SIMD2(letter.advance, 0)
            next += 1
            guard letter.font >= 0, look.isVisible, canvas.isNear(window(from: pointwiseMin(place, end) - reach, to: pointwiseMax(place, end) + reach, matrix)) else { continue }
            count += 1
            let turn = letter.turn.isNaN ? SvgMatrix.identity : .rotation(letter.turn)
            paths += type.outline(letter.font, letter.glyph, isItalic: look.letters.isItalic).map { $0.mapped {
                let (x, y) = turn.point($0 * size * letter.stretch, -$1 * size)
                return (place.x + x, place.y + y)
            } }
        }
        return paths
    }

    func painted(_ line: SvgLine, _ matrix: AffineTransform) -> SvgRect {
        let reach = line.looks.reduce(0) { max($0, 2 * $1.fontSize + ($1.stroke?.isNone == false ? 2 * $1.width * $1.miterLimit : 0)) }
        return SvgRect(around: SvgBounds(paths: [line.box]).rect.grown(Double(reach)).corners.map(matrix.moved))
    }
}

extension SvgPainter {
    private static let workOfAMarker = 1 << 9
    private static let turns: [(String, Float)] = [("grad", 0.9), ("rad", 180 / svgPi), ("turn", 360)]

    private func hasCorners(_ spot: Spot) -> Bool { spot.path.last.map { tree.elements[$0].isNamed("path", "line", "polyline", "polygon") } == true }

    func reachOfMarkers(_ spot: Spot) -> Double? {
        guard !spot.look.markers.isEmpty, hasCorners(spot) else { return 0 }
        var reach = 0.0
        for slot in 0 ..< 3 {
            guard let marker = marker(slot, spot, []), let place = enter(marker.target, marker.placed((.zero, .zero, .zero), .identity)) else { continue }
            if place.look.own.overflows || place.look.own.filter != nil { return nil }
            reach = place.window.reduce(reach) { max($0, ($1 * $1).sum().squareRoot()) }
        }
        return reach
    }

    func paintMarkers(_ spot: Spot, _ paths: [SvgPath]) {
        guard hasRoom, hasCorners(spot) else { return }
        let all = paths.reversed().map(SvgCorners.init), count = all.reduce(0) { $0 + $1.count }
        for (slot, numbers) in [0 ..< min(1, count), 1 ..< max(1, count - 1), max(0, count - 1) ..< count].enumerated() {
            guard let user = marker(slot, spot, paths) else { continue }
            var first = 0
            for corners in all {
                defer { first += corners.count }
                for number in numbers.clamped(to: first ..< first + corners.count) {
                    guard hasRoom, canvas.allows(Self.workOfAMarker) else { return }
                    paint(user.target, user.placed(corners.corner(number - first), spot.matrix))
                }
            }
        }
    }

    private final class Marker {
        let target: Int, spot: Spot, scale: Float, turn: Float, isAutomatic: Bool

        init(_ target: Int, _ spot: Spot, scale: Float, turn: Float, isAutomatic: Bool) { (self.target, self.spot, self.scale, self.turn, self.isAutomatic) = (target, spot, scale, turn, isAutomatic) }

        func placed(_ corner: SvgCorners.Corner, _ matrix: AffineTransform) -> Spot {
            var spot = spot
            let angle = isAutomatic ? SvgCorners.angle(corner) + turn : turn
            spot.matrix = matrix
            spot.matrix.prepend(AffineTransform(SvgMatrix(a: scale, b: 0, c: 0, d: scale, x: 0, y: 0).followed(by: .rotation(angle)).followed(by: .moved(corner.place.x, corner.place.y))))
            return spot
        }
    }

    private func marker(_ slot: Int, _ spot: Spot, _ paths: [SvgPath]) -> Marker? {
        guard let target = tree.element(spot.look.markers.ids[slot], named: "marker"), !spot.path.contains(target), spot.path.count < Self.depth - 2 else { return nil }
        var user = Spot(look: inherited(target), matrix: spot.matrix, view: spot.view, opacity: spot.opacity, isMasked: spot.isMasked, mask: spot.mask, path: spot.path)
        user.user = User(spot, paths)
        let element = tree.elements[target], orient = element["orient"] ?? [], isAutomatic = orient.starts(Array("auto".utf8), at: orient.startIndex)
        let turn = Float(orient.number) * (Self.turns.first { orient.suffix($0.0.utf8.count).isWord($0.0) }?.1 ?? 1)
        return Marker(target, user, scale: element["markerUnits"]?.isWord("userspaceonuse") == true ? 1 : spot.look.width,
                      turn: !isAutomatic ? turn : slot == 0 && orient.isWord("auto-start-reverse") ? 180 : 0, isAutomatic: isAutomatic)
    }

    func placeMarker(_ element: SvgTree.Element, _ spot: inout Spot) -> Bool {
        func length(_ name: String, _ standard: Float, of whole: Float) -> Float {
            guard let value = element[name], value.startsNumber(at: value.startIndex) else { return standard }
            return value.pixels(fontSize: spot.look.fontSize, from: 0, of: whole)
        }
        let room = SIMD2(length("markerWidth", 3, of: spot.view.x), length("markerHeight", 3, of: spot.view.y))
        guard room.x > 0, room.y > 0 else { return false }
        let frame = SvgFrame(element["viewBox"]), matrix = frame?.matrix(into: room, element["preserveAspectRatio"]) ?? .identity
        let origin = frame?.origin ?? .zero, size = frame?.size ?? room
        func anchor(_ name: String, _ axis: Int, _ words: [String]) -> Float {
            if let place = words.firstIndex(where: { element[name]?.isWord($0) == true }) { return origin[axis] + size[axis] * Float(place) / 2 }
            return length(name, 0, of: size[axis])
        }
        let (x, y) = matrix.point(anchor("refX", 0, ["left", "center", "right"]), anchor("refY", 1, ["top", "center", "bottom"]))
        spot.matrix.prepend(AffineTransform(.moved(-x, -y)))
        if !spot.look.own.overflows { spot.window = window(room, spot.matrix) }
        spot.matrix.prepend(AffineTransform(matrix))
        spot.view = size
        return true
    }
}
