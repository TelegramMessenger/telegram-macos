import Foundation

struct SvgTile: Hashable {
    let owner: Int, width: Int, height: Int
    let numbers: [Float]
}

extension SvgPainter {
    private static let mostLayer = 6_291_456.0, mostTile = 4_194_304.0, mostSide = 8192.0, mostBlur = 532.0

    private func units(_ value: SvgText?, isBoxByDefault: Bool, _ spot: Spot, _ box: SvgRect) -> SvgFrameOfUnits {
        SvgFrameOfUnits(isBox: value?.isWord(isBoxByDefault ? "userspaceonuse" : "objectboundingbox") == true ? !isBoxByDefault : isBoxByDefault, box: box, view: SvgPoint(Double(spot.view.x), Double(spot.view.y)), fontSize: spot.look.fontSize)
    }

    func box(_ spot: Spot) -> SvgRect? {
        var local = spot
        local.matrix = .identity
        return bounds(local)?.rect
    }

    private func region(of element: Int, units name: String, _ spot: Spot) -> SvgRect? {
        let element = tree.elements[element], isBox = element[name]?.isWord("userspaceonuse") != true, box = isBox ? box(spot) : SvgRect(low: .zero, high: .zero)
        guard let box, canvas.allows(element.cost) else { return nil }
        let units = units(element[name], isBoxByDefault: true, spot, box), size = isBox ? box.size : units.view, low = box.low - size * 0.1
        let result = units.rect(or: SvgRect(low: low, high: low + size * 1.2)) { element[$0] }
        return result.isEmpty ? nil : result
    }

    func region(of mask: Int, _ spot: Spot) -> [SvgPoint]? { region(of: mask, units: "maskUnits", spot)?.corners.map(spot.matrix.moved) }

    func filtered(_ part: Part) -> Bool {
        guard let text = part.filter else { return false }
        for isSmall in [false, true] where canvas.store.hasEffects {
            if let isDone = canvas.attempt({ filtered(part, text, isSmall: isSmall) }) { return isDone }
        }
        return false
    }

    private func filtered(_ part: Part, _ text: SvgText, isSmall: Bool) -> Bool {
        guard canvas.allows(text.count / 4), let parts = SvgFilterPart.read(text, tree) else { return false }
        switch layer(parts, part, isSmall: isSmall) {
        case .plain: return false
        case .empty: return true
        case let .drawn(layer):
            if let film = developed(layer) { paint(film, layer, part.spot) }
            return true
        }
    }

    private func developed(_ layer: SvgFilterLayer) -> SvgFilm? {
        layer.steps.reduce(film(of: layer)) { film, steps in film.flatMap { SvgEffect.develop(steps, $0, canvas.store) } }
    }

    private func film(of layer: SvgFilterLayer) -> SvgFilm? {
        guard let sheet = SvgRasterCanvas(width: layer.box.columns.count, height: layer.box.rows.count, store: canvas.store) else { return nil }
        SvgPainter(tree, sheet, type).paintAll(layer.part)
        return sheet.film(at: layer.box)
    }

    private func paint(_ film: SvgFilm, _ layer: SvgFilterLayer, _ spot: Spot) {
        guard let texture = film.texture() else { return }
        var place = AffineTransform(SvgPoint(1, 1), SvgPoint(Double(film.box.columns.lowerBound), Double(film.box.rows.lowerBound)))
        place.append(layer.toDevice)
        let corners = SvgRect(low: .zero, high: SvgPoint(Double(texture.width), Double(texture.height))).corners.map(place.moved)
        if let ink = SvgTextureInk(texture, place, opacity: spot.opacity) { canvas.paint([corners], isEvenOdd: false, .texture(ink), inside: spot.mask) }
    }

    private func painted(_ part: Part) -> SvgRect? {
        let children = children(part.spot)
        if children.isEmpty { return painted(part.spot) }
        var known: SvgRect?
        for child in children {
            guard let inner = self.part(child, part.spot), let rect = hasFilter(inner) ? .everything : painted(inner) else { continue }
            known = known?.union(rect) ?? rect
        }
        return known
    }

    private func hasFilter(_ part: Part) -> Bool { part.spot.look.own.filter != nil }

    private func painted(_ spot: Spot) -> SvgRect? {
        if tree.elements[spot.path[spot.path.count - 1]].isNamed("text") { return line(spot).map { painted($0, spot.matrix).orEverything } }
        guard let box = bounds(spot)?.rect else { return nil }
        guard let markers = reachOfMarkers(spot) else { return .everything }
        let look = spot.look, line = look.stroke?.isNone == false ? Double(look.width) * Double(max(1.5, look.join == 0 ? look.miterLimit : 0)) : 0
        return box.grown(max(line, markers * 1.5) * spot.matrix.scale).orEverything
    }

    private func layer(_ parts: [SvgFilterPart], _ part: Part, isSmall: Bool) -> SvgFiltered {
        let spot = part.spot
        var local = spot
        local.matrix = .identity
        let painted = painted(Part(local)), mostLayer = isSmall ? Self.mostLayer / 4 : Self.mostLayer
        let matrix = spot.matrix, isPlain = matrix.m12 == 0 && matrix.m21 == 0
        var scale = isPlain ? SvgPoint(Double(matrix.m11), Double(matrix.m22)) : SvgPoint(length(matrix.m11, matrix.m12), length(matrix.m21, matrix.m22)), origin = isPlain ? SvgPoint(Double(matrix.tX), Double(matrix.tY)) : .zero, mostBlur = Self.mostBlur
        if isSmall { (scale, origin, mostBlur) = (scale / 2, origin / 2, mostBlur / 2) }
        for _ in 0 ..< 8 {
            guard scale.x != 0, scale.y != 0, let toUser = AffineTransform(scale, origin).svgInverse else { return .empty }
            var toDevice = toUser
            toDevice.append(matrix)
            guard var back = toDevice.svgInverse else { return .empty }
            let view = SvgRect(around: canvas.corners.map(back.moved)), visible = SvgBox(from: (view.low + 0.001).rounded(.down), to: (view.high - 0.001).rounded(.up))
            guard let draft = recipes(parts, spot, scale, origin, SvgBox(from: SvgPoint(repeating: -.greatestFiniteMagnitude), to: SvgPoint(repeating: .greatestFiniteMagnitude)), mostBlur) else { return .plain }
            guard let regions = draft.regions else { return .empty }
            let reach = draft.steps.joined().reduce(SvgPoint.zero as SvgPoint?) { known, step in known.flatMap { known in step.reach.map { known + $0 } } }
            let room = reach.map(visible.grown) ?? regions.reduce(visible) { $0.union($1 ?? $0) }, first = regions[0]?.clamped(to: room) ?? room
            guard first.count > 0 else { return .empty }
            let ink = painted.map { rect in
                let sides = SvgRect(around: rect.corners.map { $0 * scale + origin })
                return SvgBox(from: sides.low.rounded(.down) - 1, to: sides.high.rounded(.up) + 1).clamped(to: first.grown(reach ?? .zero)).clamped(to: room)
            } ?? first.clamped(to: SvgBox(0 ..< 0, 0 ..< 0))
            let box = ink.count > 0 ? ink : SvgBox(first.columns.prefix(1), first.rows.prefix(1)), whole = zip(draft.steps, regions).reduce(box) { known, part in
                known.union((part.0.contains(where: \.fillsItsBox) ? room : box.grown(reach ?? .zero)).clamped(to: part.1 ?? room))
            }
            let fit = min(1, (mostLayer / Double(whole.count)).squareRoot(), Self.mostSide / Double(whole.columns.count), Self.mostSide / Double(whole.rows.count))
            if fit < 1 {
                (scale, origin, mostBlur) = (scale * fit * 0.95, origin * fit * 0.95, mostBlur * fit * 0.95)
                if mostBlur < 8 { return .plain }
                continue
            }
            guard let steps = recipes(parts, spot, scale, origin, room, mostBlur)?.steps else { return .empty }
            let corner = SvgPoint(Double(box.columns.lowerBound), Double(box.rows.lowerBound))
            back.append(AffineTransform(SvgPoint(1, 1), -corner))
            let inner = Part(spot.moved(by: back))
            (inner.children, inner.content, inner.filter) = (part.children, part.content, part.filter)
            (inner.spot.opacity, inner.spot.mask, inner.spot.isMasked, inner.spot.matrix) = (1, nil, false, AffineTransform(scale, origin - corner))
            return .drawn(SvgFilterLayer(box, inner, steps, toDevice))
        }
        return .plain
    }

    private func recipes(_ parts: [SvgFilterPart], _ spot: Spot, _ scale: SvgPoint, _ origin: SvgPoint, _ room: SvgBox, _ mostBlur: Double) -> (steps: [[SvgEffect]], regions: [SvgBox?]?)? {
        var steps: [[SvgEffect]] = [], regions: [SvgBox?] = []
        for part in parts {
            switch part {
            case let .function(name, values):
                var recipe = SvgRecipe(units(nil, isBoxByDefault: false, spot, SvgRect(low: .zero, high: .zero)), nil, scale: scale, origin: origin, room: room, mostBlur: mostBlur)
                guard canvas.allows(16 + values.count / 4), recipe.add(name, values, spot.look.color) else { return nil }
                steps.append(recipe.steps)
                regions.append(nil)
            case let .filter(filter):
                let element = tree.elements[filter]
                guard let region = region(of: filter, units: "filterUnits", spot) else { return ([], nil) }
                let isBox = element["primitiveUnits"]?.isWord("objectboundingbox") == true
                guard let box = isBox ? box(spot) : SvgRect(low: .zero, high: .zero), canvas.allows(element.children.count) else { return ([], nil) }
                var recipe = SvgRecipe(units(element["primitiveUnits"], isBoxByDefault: false, spot, box), region, scale: scale, origin: origin, room: room, mostBlur: mostBlur), base = inherited(filter)
                base.read(tree.declarations(of: filter, canvas.allows(_:)) ?? [], view: .zero)
                for child in element.children {
                    guard canvas.allows(64), let declarations = tree.declarations(of: child, canvas.allows(_:)) else { return ([], nil) }
                    let parts = tree.elements[child].children.map { tree.elements[$0] }
                    guard canvas.allows(parts.reduce(tree.elements[child].cost * 8) { $0 + $1.cost * 8 }) else { return ([], nil) }
                    var look = base
                    look.read(declarations, view: .zero)
                    guard recipe.add(tree.elements[child], parts, look) else { return nil }
                }
                steps.append(recipe.steps)
                regions.append(recipe.region)
            }
        }
        return (steps, regions)
    }

    func pattern(_ paint: SvgPaint, _ user: User) -> SvgPlacedTile? {
        guard let tile = tile(paint, user) else { return nil }
        tile.texture = canvas.store.tiles[tile.key] ?? draw(tile, user.spot.path)
        return tile.texture == nil ? nil : tile
    }

    private func tile(_ paint: SvgPaint, _ user: User) -> SvgPlacedTile? {
        guard let (paint, shape) = source(paint, user), let server = paint.server, canvas.allows(server.count / 4), let target = tree.element(server, named: "pattern") else { return nil }
        let spot = shape.spot
        var chain = [target]
        while chain.count < Self.depth, let next = tree.element(tree.elements[chain[chain.count - 1]].link, named: "pattern"), !chain.contains(next) { chain.append(next) }
        guard canvas.allows(chain.reduce(0) { $0 + tree.elements[$1].cost * 4 + tree.elements[$1].children.count }) else { return nil }
        func value(_ name: String) -> SvgText? { chain.lazy.compactMap { tree.elements[$0][name] }.first }
        guard let owner = chain.first(where: { tree.elements[$0].children.contains { tree.elements[$0].isDrawn } }), !user.spot.path.contains(owner) else { return nil }
        let box = SvgBounds(paths: shape.paths).rect, units = units(value("patternUnits"), isBoxByDefault: true, spot, box)
        let tile = units.rect(or: SvgRect(low: units.isBox ? box.low : .zero, high: units.isBox ? box.low : .zero), value)
        var matrix = value("patternTransform").map { AffineTransform(SvgMatrix($0)) } ?? .identity
        matrix.append(spot.matrix)
        let size = tile.size * SvgPoint(length(matrix.m11, matrix.m12), length(matrix.m21, matrix.m22))
        guard !tile.isEmpty, size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return nil }
        let fit = min(1, (Self.mostTile / size.x / size.y).squareRoot(), Self.mostSide / size.x, Self.mostSide / size.y), width = Int(max(1, (size.x * fit - 0.001).rounded(.up))), height = Int(max(1, (size.y * fit - 0.001).rounded(.up)))
        let step = SvgPoint(tile.size.x / Double(width), tile.size.y / Double(height)), frame = SvgFrame(value("viewBox")), isBox = value("patternContentUnits")?.isWord("objectboundingbox") == true
        var content = AffineTransform(isBox && frame == nil ? box.size : SvgPoint(1, 1), .zero), view = spot.view
        if let frame {
            content = AffineTransform(frame.matrix(into: SIMD2(Float(tile.size.x), Float(tile.size.y)), value("preserveAspectRatio")))
            view = frame.size
        }
        content.append(AffineTransform(1 / step, .zero))
        let key = SvgTile(owner: owner, width: width, height: height, numbers: [content.m11, content.m22, content.tX, content.tY].map { Float($0) } + [view.x, view.y])
        matrix.prepend(AffineTransform(step, tile.low))
        return SvgPlacedTile(key, content, view, matrix)
    }

    private func draw(_ tile: SvgPlacedTile, _ path: [Int]) -> SvgTexture? {
        guard let sheet = SvgRasterCanvas(width: tile.key.width, height: tile.key.height, store: canvas.store) else { return nil }
        let painter = SvgPainter(tree, sheet, type)
        guard let part = painter.part(of: tile, path) else { return nil }
        for child in painter.children(part.spot) { painter.paint(child, part.spot) }
        canvas.store.tiles[tile.key] = sheet.texture()
        return canvas.store.tiles[tile.key]
    }

    private func part(of tile: SvgPlacedTile, _ path: [Int]) -> Part? {
        part(tile.key.owner, Spot(look: inherited(tile.key.owner), matrix: tile.content, view: tile.view, path: path))
    }
}

private extension SvgPainter.Spot {
    func moved(by matrix: AffineTransform) -> SvgPainter.Spot {
        var result = self
        result.matrix.append(matrix)
        result.window = window.map(matrix.moved)
        result.user = user.map { SvgPainter.User($0.spot.moved(by: matrix), $0.paths) }
        return result
    }
}

final class SvgPlacedTile {
    let key: SvgTile, content: AffineTransform, view: SIMD2<Float>, matrix: AffineTransform
    var texture: SvgTexture?

    init(_ key: SvgTile, _ content: AffineTransform, _ view: SIMD2<Float>, _ matrix: AffineTransform) { (self.key, self.content, self.view, self.matrix) = (key, content, view, matrix) }

    func shade(opacity: Float) -> SvgShade? { texture.flatMap { SvgTextureInk($0, matrix, opacity: opacity, repeats: true) }.map(SvgShade.texture) }
}

private final class SvgFilterLayer {
    let box: SvgBox, part: SvgPainter.Part, steps: [[SvgEffect]], toDevice: AffineTransform

    init(_ box: SvgBox, _ part: SvgPainter.Part, _ steps: [[SvgEffect]], _ toDevice: AffineTransform) { (self.box, self.part, self.steps, self.toDevice) = (box, part, steps, toDevice) }
}

private enum SvgFiltered {
    case plain, empty, drawn(SvgFilterLayer)
}

extension SvgPainter {
    private func levels(_ index: Int) -> [SvgTexture] {
        if let known = canvas.store.pictures[index] { return known }
        canvas.store.pictures[index] = []
        let element = tree.elements[index]
        guard let link = element["href"] ?? element["xlink:href"], canvas.allows(link.count / 4), let file = link.dataFile, let texture = canvas.store.picture(file) else {
            if canvas.store.isFull { canvas.store.pictures[index] = nil }
            return []
        }
        canvas.store.pictures[index] = [texture]
        return [texture]
    }

    func pictureRect(_ spot: Spot) -> SvgRect? {
        let index = spot.path[spot.path.count - 1], element = tree.elements[index], units = units(nil, isBoxByDefault: false, spot, SvgRect(low: .zero, high: .zero))
        guard canvas.allows(element.cost) else { return nil }
        var size = SvgPoint(units.length(element["width"], isHigh: false) ?? 0, units.length(element["height"], isHigh: true) ?? 0)
        let isWide = units.length(element["width"], isHigh: false) == nil, isHigh = units.length(element["height"], isHigh: true) == nil
        if isWide || isHigh, let picture = levels(index).first {
            let own = SvgPoint(Double(picture.width), Double(picture.height))
            if isWide { size.x = isHigh ? own.x : size.y * own.x / own.y }
            if isHigh { size.y = isWide ? own.y : size.x * own.y / own.x }
        }
        let low = SvgPoint(units.length(element["x"], isHigh: false) ?? 0, units.length(element["y"], isHigh: true) ?? 0), rect = SvgRect(low: low, high: low + size)
        return rect.isEmpty ? nil : rect
    }

    func paintPicture(_ spot: Spot) {
        let index = spot.path[spot.path.count - 1]
        guard let rect = pictureRect(spot), let picture = levels(index).first else { return }
        let own = SvgPoint(Double(picture.width), Double(picture.height)), room = SIMD2(Float(rect.size.x), Float(rect.size.y))
        var place = AffineTransform(SvgFrame(size: SIMD2(Float(own.x), Float(own.y))).matrix(into: room, tree.elements[index]["preserveAspectRatio"]))
        place.append(AffineTransform(SvgPoint(1, 1), rect.low))
        let ends = [SvgPoint.zero, own].map(place.moved), low = SvgPoint(max(rect.low.x, ends[0].x), max(rect.low.y, ends[0].y)), high = SvgPoint(min(rect.high.x, ends[1].x), min(rect.high.y, ends[1].y))
        place.append(spot.matrix)
        var level = 0, shrink = min(length(place.m11, place.m12), length(place.m21, place.m22))
        while shrink > 0, shrink <= 0.5, spot.look.isSmooth, let known = canvas.store.pictures[index], known[level].width > 1 || known[level].height > 1 {
            (level, shrink) = (level + 1, shrink * 2)
            if known.count == level {
                guard let next = known[level - 1].half(canvas.store) else { return }
                canvas.store.pictures[index]?.append(next)
            }
        }
        guard let texture = canvas.store.pictures[index]?[level] else { return }
        place.prepend(AffineTransform(own / SvgPoint(Double(texture.width), Double(texture.height)), .zero))
        guard let ink = SvgTextureInk(texture, place, opacity: spot.opacity, isSmooth: spot.look.isSmooth) else { return }
        canvas.paint([SvgRect(low: low, high: high).corners.map(spot.matrix.moved)], isEvenOdd: false, .texture(ink), inside: spot.mask)
    }
}

enum SvgFilterPart {
    case function(String, SvgText), filter(Int)

    static func read(_ text: SvgText, _ tree: SvgTree) -> [SvgFilterPart]? {
        var parts: [SvgFilterPart] = [], rest = text.trimmed
        while !rest.isEmpty {
            guard parts.count < 64, let open = rest.firstIndex(of: UInt8(ascii: "(")) else { return nil }
            var depth = 0
            guard let end = rest[open...].firstIndex(where: { byte in
                if byte == UInt8(ascii: "(") { depth += 1 }
                if byte == UInt8(ascii: ")") { depth -= 1 }
                return depth == 0
            }) else { return nil }
            let name = String(decoding: rest[..<open].prefix(16), as: UTF8.self).lowercased()
            if name == "url" {
                if let filter = tree.element(rest[...end].reference, named: "filter") { parts.append(.filter(filter)) }
            } else {
                parts.append(.function(name, rest[(open + 1) ..< end].trimmed))
            }
            rest = rest[(end + 1)...].trimmed
        }
        return parts.isEmpty ? nil : parts
    }
}

private func length(_ x: CGFloat, _ y: CGFloat) -> Double { (Double(x) * Double(x) + Double(y) * Double(y)).squareRoot() }

private extension AffineTransform {
    init(_ scale: SvgPoint, _ origin: SvgPoint) { self.init(m11: CGFloat(scale.x), m12: 0, m21: 0, m22: CGFloat(scale.y), tX: CGFloat(origin.x), tY: CGFloat(origin.y)) }
}

private extension ArraySlice where Element == UInt8 {
    var dataFile: Data? {
        guard starts(Array("data:".utf8), at: startIndex, ignoresCase: true), let comma = firstIndex(of: UInt8(ascii: ",")) else { return nil }
        let head = String(decoding: self[startIndex ..< comma].filter { !svgIsSpace($0) }.suffix(16), as: UTF8.self).lowercased()
        var body: [UInt8] = [], index = comma + 1
        while index < endIndex {
            if self[index] == UInt8(ascii: "%"), index + 2 < endIndex, let byte = UInt8(String(decoding: self[(index + 1) ... (index + 2)], as: UTF8.self), radix: 16) {
                body.append(byte)
                index += 3
            } else {
                body.append(self[index])
                index += 1
            }
        }
        guard head.hasSuffix(";base64") else { return Data(body) }
        body.removeAll { svgIsSpace($0) || $0 == UInt8(ascii: "=") }
        body.append(contentsOf: repeatElement(UInt8(ascii: "="), count: (4 - body.count % 4) % 4))
        return Data(base64Encoded: Data(body))
    }
}
