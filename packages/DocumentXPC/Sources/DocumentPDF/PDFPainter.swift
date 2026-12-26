import Foundation
import PathRaster
import Svg

final class PDFPainter {
    private struct Ink {
        var space = PDFColorSpace.gray, color = PDFColor(0, 0, 0, 1)
        var pattern: PDFObject?
    }

    private struct State {
        var matrix: PDFMatrix, clip: PDFClip
        var fill = Ink(), stroke = Ink(), fillAlpha: Float = 1, strokeAlpha: Float = 1, blend = PDFBlend.normal, mask: PDFSheet<UInt8>?
        var width = 1.0, cap: Int32 = 0, join: Int32 = 0, miter = 10.0, dash: [Double] = [], phase = 0.0
        var font: PDFFont?, size = 0.0, spacing = 0.0, wordSpacing = 0.0, stretch = 1.0, leading = 0.0, rise = 0.0, mode = 0
    }

    private struct Tint { let pattern: PDFReference, matrix: PDFMatrix, color: PDFColor, paint: PDFPaint }
    private struct Piece { let place: PDFPoint, end: PDFPoint, size: Double, text: String }

    private static let deepest = 24, mostContours = 1 << 20, mostOperands = 1 << 17, mostPictures = 64 << 20
    private static let shortNames = ["W": "Width", "H": "Height", "BPC": "BitsPerComponent", "CS": "ColorSpace", "F": "Filter", "DP": "DecodeParms", "IM": "ImageMask", "D": "Decode", "I": "Interpolate"]

    private let file: PDFFile
    private let findFonts: SvgFonts
    private let canvas: PDFCanvas
    private let isTextOnly: Bool
    private var state: State, saved: [State] = []
    private var path: [PDFContour] = [], place = PDFPoint(), waitingClip: Bool?
    private var text = PDFMatrix(), line = PDFMatrix(), textClip: [[PDFPoint]] = [], textPoints = 0
    private var fonts: [PDFReference: PDFFont] = [:], systems: [SvgFontStyle: [SvgFont]] = [:], pictures: [PDFReference: (key: [Int], picture: PDFPicture)] = [:]
    private var base: PDFMatrix, tint: Tint?
    private var depth = 0, isInked = false, hidden = 0, marks: [Bool] = [], openForms: Set<PDFReference> = []
    private var pieces: [Piece] = [], units = 0
    private lazy var hiddenGroups = readHiddenGroups()

    init(_ file: PDFFile, _ canvas: PDFCanvas, _ matrix: PDFMatrix, isTextOnly: Bool = false, fonts: @escaping SvgFonts) {
        (self.file, self.canvas, self.isTextOnly, findFonts) = (file, canvas, isTextOnly, fonts)
        (state, base) = (State(matrix: matrix, clip: canvas.whole), matrix)
    }

    func draw(_ page: PDFFile.Page) {
        let contents = file.array(page.dictionary["Contents"]) ?? [page.dictionary["Contents"] ?? .null]
        var bytes: [UInt8] = []
        for part in contents where bytes.count < 1 << 27 { if let stream = file.stream(part), let data = PDFFilters.data(stream, file) { bytes += data + [10] } }
        let start = state
        run(bytes, page.resources)
        (state, saved) = (start, [])
        for object in file.array(page.dictionary["Annots"])?.prefix(4096) ?? [] {
            guard let note = file.dictionary(object), (file.integer(note["F"]) ?? 0) & 0x22 == 0, file.name(note["Subtype"]) != "Popup", let box = file.box(note["Rect"]) else { continue }
            guard let looks = file.dictionary(note["AP"]) else {
                state = start
                mark(note, box)
                continue
            }
            var look = file.stream(looks["N"])
            if look == nil, let choices = file.dictionary(looks["N"]) { look = file.name(note["AS"]).flatMap { file.stream(choices[$0]) } }
            guard let look, let frame = file.box(look.dictionary["BBox"]), !isHidden(note["OC"]) else { continue }
            let corners = frame.corners.map { file.matrix(look.dictionary["Matrix"])($0) }, xs = corners.map(\.x), ys = corners.map(\.y)
            let left = xs.min() ?? 0, bottom = ys.min() ?? 0, width = (xs.max() ?? 0) - left, height = (ys.max() ?? 0) - bottom
            guard width > 0, height > 0 else { continue }
            let across = box.width / width, up = box.height / height
            state = start
            state.matrix = PDFMatrix(across, 0, 0, up, box.left - left * across, box.bottom - bottom * up) * state.matrix
            form(look, nil, page.resources)
        }
    }

    private func mark(_ note: [String: PDFObject], _ box: PDFBox) {
        guard !isTextOnly, let kind = file.name(note["Subtype"]) else { return }
        func color(_ key: String) -> PDFColor? { file.numbers(note[key]).flatMap { $0.count == 1 ? PDFColorSpace.gray.color($0) : $0.count == 3 ? PDFColorSpace.rgb.color($0) : $0.count == 4 ? PDFColorSpace.cmyk.color($0) : nil } }
        func line(_ points: [PDFPoint]) -> PDFContour {
            var contour = PDFContour(points[0])
            points.dropFirst().forEach { contour.line(to: $0) }
            return contour
        }
        let ink = color("C"), corners = file.numbers(note["QuadPoints"]) ?? []
        state.width = file.number(file.dictionary(note["BS"])?["W"]) ?? file.numbers(note["Border"]).flatMap { $0.count > 2 ? $0[2] : nil } ?? 1
        (state.stroke.color, state.fill.color) = (ink ?? state.stroke.color, ink ?? state.fill.color)
        state.strokeAlpha = Float(max(0, min(1, file.number(note["CA"]) ?? 1)))
        state.fillAlpha = state.strokeAlpha
        switch kind {
        case "Highlight", "Underline", "StrikeOut", "Squiggly":
            guard ink != nil else { return }
            for index in stride(from: 0, to: min(corners.count, 8192) - 7, by: 8) {
                let quad = (0 ..< 4).map { PDFPoint(corners[index + $0 * 2], corners[index + $0 * 2 + 1]) }
                if kind == "Highlight" {
                    state.blend = .multiply
                    path = [line([quad[0], quad[1], quad[3], quad[2]])]
                } else {
                    let rise = kind == "StrikeOut" ? 0.45 : 0.08
                    path = [line([quad[2] + (quad[0] - quad[2]) * rise, quad[3] + (quad[1] - quad[3]) * rise])]
                }
                finish(fills: kind == "Highlight", strokes: kind != "Highlight", isEvenOdd: false, [:])
            }
        case "Square", "Circle":
            let half = state.width / 2, left = box.left + half, right = box.right - half, bottom = box.bottom + half, top = box.top - half, inner = color("IC")
            guard left < right, bottom < top else { return }
            if kind == "Square" { path = [line([PDFPoint(left, bottom), PDFPoint(right, bottom), PDFPoint(right, top), PDFPoint(left, top)])] } else {
                let middle = PDFPoint((left + right) / 2, (bottom + top) / 2), size = PDFPoint((right - left) / 2, (top - bottom) / 2), bend = 0.5523
                let circle = [(1, 0), (1, bend), (bend, 1), (0, 1), (-bend, 1), (-1, bend), (-1, 0), (-1, -bend), (-bend, -1), (0, -1), (bend, -1), (1, -bend), (1, 0)] as [(Double, Double)]
                path = [PDFContour(points: circle.map { middle + PDFPoint($0.0, $0.1) * size }, isClosed: true)]
            }
            path[0].isClosed = true
            state.fill.color = inner ?? state.fill.color
            finish(fills: inner != nil, strokes: ink != nil && state.width > 0, isEvenOdd: false, [:])
        case "Ink", "Line", "PolyLine", "Polygon":
            var room = Self.mostOperands * 4
            let lists = kind == "Ink" ? (file.array(note["InkList"]) ?? []).prefix(4096).compactMap { list -> [Double]? in
                guard room > 0, let numbers = file.numbers(list) else { return nil }
                room -= numbers.count
                return numbers
            } : [file.numbers(note[kind == "Line" ? "L" : "Vertices"]) ?? []]
            path = lists.filter { $0.count >= 4 }.map { list in line((0 ..< min(list.count / 2, 1 << 16)).map { PDFPoint(list[$0 * 2], list[$0 * 2 + 1]) }) }
            if kind == "Polygon", !path.isEmpty { path[0].isClosed = true }
            finish(fills: false, strokes: ink != nil && state.width > 0, isEvenOdd: false, [:])
        default: break
        }
    }

    private func readHiddenGroups() -> Set<PDFReference> {
        guard let settings = file.dictionary(file.dictionary(file.dictionary(file.trailer["Root"])?["OCProperties"])?["D"]) else { return [] }
        var hidden = Set((file.array(settings["OFF"]) ?? []).compactMap(\.reference))
        if file.name(settings["BaseState"]) == "OFF" {
            hidden = Set((file.array(file.dictionary(file.dictionary(file.trailer["Root"])?["OCProperties"])?["OCGs"]) ?? []).compactMap(\.reference))
            hidden.subtract((file.array(settings["ON"]) ?? []).compactMap(\.reference))
        }
        return hidden
    }

    private func isHidden(_ object: PDFObject?) -> Bool {
        guard let object, !hiddenGroups.isEmpty else { return false }
        if let reference = object.reference, hiddenGroups.contains(reference) { return true }
        guard let values = file.dictionary(object), file.name(values["Type"]) == "OCMD" else { return false }
        let groups = (file.array(values["OCGs"]) ?? [values["OCGs"] ?? .null]).compactMap(\.reference)
        guard !groups.isEmpty else { return false }
        switch file.name(values["P"]) {
        case "AllOn": return groups.contains(where: hiddenGroups.contains)
        case "AnyOff": return !groups.contains(where: hiddenGroups.contains)
        case "AllOff": return !groups.allSatisfy(hiddenGroups.contains)
        default: return groups.allSatisfy(hiddenGroups.contains)
        }
    }

    private func run(_ bytes: [UInt8], _ resources: [String: PDFObject]) {
        guard depth < Self.deepest, file.budget.spend(bytes.count, 4) else { return }
        depth += 1
        let floor = saved.count, outer = (path, place, waitingClip, text, line, hidden, marks)
        (path, waitingClip) = ([], nil)
        defer {
            depth -= 1
            if saved.count > floor {
                state = saved[floor]
                saved.removeLast(saved.count - floor)
            }
            (path, place, waitingClip, text, line, hidden, marks) = outer
        }
        var lexer = PDFLexer(bytes), values: [PDFObject] = [], start = 0
        while let object = lexer.next() {
            guard case let .word(word) = object else {
                if lexer.made - start > Self.mostOperands { values = [] } else { values.append(object) }
                if values.count > 512 { values.removeFirst(256) }
                continue
            }
            guard file.budget.spend(512) else { return }
            if word == "BI" { inline(&lexer, resources) } else if word == "Q" {
                if saved.count > floor, let last = saved.popLast() { state = last }
            } else {
                perform(word, values, resources)
            }
            values.removeAll(keepingCapacity: true)
            start = lexer.made
        }
    }

    private func perform(_ word: String, _ values: [PDFObject], _ resources: [String: PDFObject]) {
        func number(_ index: Int) -> Double {
            guard index < values.count, let value = values[index].number, value.isFinite else { return 0 }
            return max(-1e12, min(1e12, value))
        }
        func point(_ index: Int) -> PDFPoint { PDFPoint(number(index), number(index + 1)) }
        func named(_ kind: String) -> PDFObject? { values.last?.name.flatMap { file.dictionary(resources[kind])?[$0] } }
        switch word {
        case "q": if saved.count < 512 { saved.append(state) }
        case "cm": if values.count >= 6 { state.matrix = PDFMatrix((0 ..< 6).map(number)) * state.matrix }
        case "w": state.width = abs(number(0))
        case "J": state.cap = Int32(max(0, min(2, number(0))))
        case "j": state.join = Int32(max(0, min(2, number(0))))
        case "M": state.miter = max(1, number(0))
        case "d":
            guard case let .array(list)? = values.first else { return }
            let dash = list.prefix(64).map { abs($0.number ?? 0) }
            (state.dash, state.phase) = (dash.reduce(0, +) > 0 ? dash : [], number(1))
        case "gs": if let look = file.dictionary(named("ExtGState")) { apply(look, resources) }
        case "m":
            place = point(0)
            if path.count < Self.mostContours { path.append(PDFContour(place)) }
        case "l":
            place = point(0)
            if path.isEmpty { path.append(PDFContour(place)) } else {
                reopen()
                path[path.count - 1].line(to: place)
            }
        case "c": curve(point(0), point(2), point(4))
        case "v": curve(place, point(0), point(2))
        case "y": curve(point(0), point(2), point(2))
        case "h":
            guard !path.isEmpty else { return }
            path[path.count - 1].isClosed = true
            place = path[path.count - 1].points[0]
        case "re":
            let start = point(0), size = point(2)
            var box = PDFContour(start)
            box.line(to: start + PDFPoint(size.x, 0))
            box.line(to: start + size)
            box.line(to: start + PDFPoint(0, size.y))
            box.isClosed = true
            if path.count < Self.mostContours { path.append(box) }
            place = start
        case "S", "s", "f", "F", "f*", "B", "B*", "b", "b*", "n":
            if word == "s" || word.hasPrefix("b"), !path.isEmpty { path[path.count - 1].isClosed = true }
            finish(fills: "fFBb".contains(word.prefix(1)), strokes: "SsBb".contains(word.prefix(1)), isEvenOdd: word.hasSuffix("*"), resources)
        case "W": waitingClip = false
        case "W*": waitingClip = true
        case "CS", "cs":
            guard !isInked, let space = PDFColorSpace.read(values.last, resources, file) else { return }
            let ink = Ink(space: space, color: space.color(space.start))
            if word == "CS" { state.stroke = ink } else { state.fill = ink }
        case "SC", "SCN", "sc", "scn":
            guard !isInked else { return }
            var ink = word.hasPrefix("S") ? state.stroke : state.fill
            let numbers = values.compactMap(\.number)
            if case let .pattern(base) = ink.space.kind {
                ink.pattern = named("Pattern")
                if let base { ink.color = base.color(numbers) }
            } else {
                ink.color = ink.space.color(numbers)
            }
            if word.hasPrefix("S") { state.stroke = ink } else { state.fill = ink }
        case "G", "RG", "K", "g", "rg", "k":
            guard !isInked else { return }
            let space = word.lowercased() == "g" ? PDFColorSpace.gray : word.lowercased() == "rg" ? .rgb : .cmyk
            let ink = Ink(space: space, color: space.color((0 ..< space.components).map(number)))
            if word == word.uppercased() { state.stroke = ink } else { state.fill = ink }
        case "sh": if hidden == 0, !isTextOnly { shade(named("Shading"), resources) }
        case "Do":
            guard hidden == 0, let object = named("XObject"), let stream = file.stream(object), !isHidden(stream.dictionary["OC"]) else { return }
            switch file.name(stream.dictionary["Subtype"]) {
            case "Form": form(stream, object.reference, resources)
            case "Image": if !isTextOnly { image(stream, object.reference, resources) }
            default: break
            }
        case "BMC", "BDC":
            var isOff = false
            if word == "BDC", values.first?.name == "OC", let name = values.last?.name { isOff = isHidden(file.dictionary(resources["Properties"])?[name]) }
            marks.append(isOff)
            if isOff { hidden += 1 }
        case "EMC": if marks.popLast() == true { hidden -= 1 }
        case "BT": (text, line) = (PDFMatrix(), PDFMatrix())
        case "ET":
            if !textClip.isEmpty { state.clip = canvas.clip(textClip, isEvenOdd: false, state.clip) }
            (textClip, textPoints) = ([], 0)
        case "Tc": state.spacing = number(0)
        case "Tw": state.wordSpacing = number(0)
        case "Tz": state.stretch = number(0) / 100
        case "TL": state.leading = number(0)
        case "Ts": state.rise = number(0)
        case "Tr": state.mode = Int(max(0, min(7, number(0))))
        case "Tf":
            state.size = number(1)
            state.font = font(values.first?.name.flatMap { file.dictionary(resources["Font"])?[$0] } ?? .dictionary(["Subtype": .name("Type1"), "BaseFont": .name("Helvetica")]))
        case "Td": move(point(0))
        case "TD":
            state.leading = -number(1)
            move(point(0))
        case "Tm": if values.count >= 6 { (text, line) = (PDFMatrix((0 ..< 6).map(number)), PDFMatrix((0 ..< 6).map(number))) }
        case "T*": move(PDFPoint(0, -state.leading))
        case "Tj": show(values.last?.string, resources)
        case "'", "\"":
            if word == "\"" { (state.wordSpacing, state.spacing) = (number(0), number(1)) }
            move(PDFPoint(0, -state.leading))
            show(values.last?.string, resources)
        case "TJ":
            guard case let .array(list)? = values.last else { return }
            for value in list {
                if let step = value.number {
                    let distance = -step / 1000 * state.size
                    text = PDFMatrix(1, 0, 0, 1, state.font?.isVertical == true ? 0 : distance * state.stretch, state.font?.isVertical == true ? distance : 0) * text
                } else {
                    show(value.string, resources)
                }
            }
        case "d1": isInked = true
        default: break
        }
    }

    private func move(_ step: PDFPoint) {
        line = PDFMatrix(1, 0, 0, 1, step.x, step.y) * line
        text = line
    }

    private func curve(_ first: PDFPoint, _ second: PDFPoint, _ end: PDFPoint) {
        if path.isEmpty { path.append(PDFContour(first)) }
        reopen()
        path[path.count - 1].points += [first, second, end]
        place = end
    }

    private func reopen() {
        guard let last = path.last, last.isClosed else { return }
        path.append(PDFContour(last.points[0]))
    }

    private func apply(_ look: [String: PDFObject], _ resources: [String: PDFObject]) {
        file.budget.spend(look.count, 64)
        for (key, object) in look {
            let value = file.resolve(object)
            switch key {
            case "LW": state.width = abs(value.number ?? state.width)
            case "LC": state.cap = Int32(max(0, min(2, value.number ?? 0)))
            case "LJ": state.join = Int32(max(0, min(2, value.number ?? 0)))
            case "ML": state.miter = max(1, value.number ?? 10)
            case "D":
                guard let pair = file.array(value), pair.count == 2, let dash = file.numbers(pair[0]) else { continue }
                (state.dash, state.phase) = (dash.contains { $0 > 0 } ? dash.prefix(64).map(abs) : [], file.number(pair[1]) ?? 0)
            case "Font":
                guard let pair = file.array(value), pair.count == 2 else { continue }
                (state.font, state.size) = (font(pair[0]), file.number(pair[1]) ?? 0)
            case "CA": state.strokeAlpha = Float(max(0, min(1, value.number ?? 1)))
            case "ca": state.fillAlpha = Float(max(0, min(1, value.number ?? 1)))
            case "BM": state.blend = (value.name.map { [$0] } ?? file.array(value)?.compactMap(file.name) ?? []).lazy.compactMap(PDFBlend.init).first ?? .normal
            case "SMask": if !isTextOnly { state.mask = file.dictionary(value).flatMap { softMask($0, resources) } }
            default: break
            }
        }
    }

    private func font(_ object: PDFObject) -> PDFFont? {
        if let reference = object.reference, let font = fonts[reference] { return font }
        guard let values = file.dictionary(object) else { return nil }
        let font = PDFFont(values, file) { style in
            if let known = systems[style] { return known }
            let found = findFonts(style)
            systems[style] = found
            return found
        }
        if let reference = object.reference, let font { fonts[reference] = font }
        return font
    }

    private func finish(fills: Bool, strokes: Bool, isEvenOdd: Bool, _ resources: [String: PDFObject]) {
        defer { (path, waitingClip) = ([], nil) }
        guard !isTextOnly else { return }
        let polygons = path.isEmpty || !(fills || waitingClip != nil) ? [] : canvas.lines(path, state.matrix).map(\.points)
        if hidden == 0 {
            if fills { fill(polygons.map(Self.visible), isEvenOdd: isEvenOdd, state.fill, state.fillAlpha, resources) }
            if strokes { stroke(path, state.matrix, resources) }
        }
        if let rule = waitingClip { state.clip = path.isEmpty ? PDFClip(left: 0, top: 0, right: 0, bottom: 0) : canvas.clip(polygons, isEvenOdd: rule, state.clip) }
    }

    private static func visible(_ polygon: [PDFPoint]) -> [PDFPoint] {
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max(), right - left < 0.02 || bottom - top < 0.02, max(right - left, bottom - top) > 0.02 else { return polygon }
        let isFlat = bottom - top < 0.02, row = top.rounded(.down), column = left.rounded(.down)
        return isFlat ? [PDFPoint(left, row), PDFPoint(right, row), PDFPoint(right, row + 1), PDFPoint(left, row + 1)] : [PDFPoint(column, top), PDFPoint(column + 1, top), PDFPoint(column + 1, bottom), PDFPoint(column, bottom)]
    }

    private func fill(_ polygons: [[PDFPoint]], isEvenOdd: Bool, _ ink: Ink, _ alpha: Float, _ resources: [String: PDFObject]) {
        guard !polygons.isEmpty, let paint = paint(ink, resources) else { return }
        canvas.fill(polygons, isEvenOdd: isEvenOdd, paint, alpha: alpha, blend: state.blend, state.clip, state.mask)
    }

    private func stroke(_ path: [PDFContour], _ matrix: PDFMatrix, _ resources: [String: PDFObject]) {
        let scale = matrix.scale
        guard !path.isEmpty, scale > 1e-9, let paint = paint(state.stroke, resources) else { return }
        let tolerance = PDFCanvas.tolerance / scale, width = state.width * scale < 0.3 ? 1 / scale * (state.width == 0 ? 1 : 0.5) : state.width
        let pen = PathStroke(width: width, miterLimit: state.miter, cap: state.cap, join: state.join)
        var pieces: [[PDFPoint]] = [], left = 1 << 20
        for part in canvas.lines(path, PDFMatrix(), tolerance: tolerance).flatMap(dashed) where left > 0 {
            let used = pen.outline(part, tolerance: tolerance, room: left, into: &pieces)
            left -= used
            guard file.budget.spend(used + part.points.count, 32) else { return }
        }
        canvas.fill(pieces.map { $0.map { matrix($0) } }, isEvenOdd: false, paint, alpha: state.strokeAlpha, blend: state.blend, state.clip, state.mask)
    }

    private func dashed(_ path: PathLine) -> [PathLine] {
        guard !state.dash.isEmpty else { return [path] }
        let dash = state.dash, total = dash.reduce(0, +) * (dash.count % 2 == 1 ? 2 : 1)
        var points = path.points, parts: [PathLine] = [], index = 0, left = state.phase.truncatingRemainder(dividingBy: total)
        if path.isClosed { points.append(points[0]) }
        var length = 0.0
        for (from, to) in zip(points, points.dropFirst()) {
            let step = to - from, square: Double = step.x * step.x + step.y * step.y
            length += square.squareRoot()
        }
        let marks: Double = length / total * Double(dash.count)
        guard marks < 16384, left.isFinite, file.budget.spend(Int(marks), 1 << 10) else { return [path] }
        if left < 0 { left += total }
        while left >= dash[index % dash.count], index < dash.count * 2 {
            left -= dash[index % dash.count]
            index += 1
        }
        var rest = dash[index % dash.count] - left, part: PathLine? = index % 2 == 0 ? PathLine(points[0]) : nil
        for (from, to) in zip(points, points.dropFirst()) {
            let step = to - from, size = (step.x * step.x + step.y * step.y).squareRoot()
            guard size > 0, size.isFinite else { continue }
            var at = 0.0
            while size - at > rest {
                at += rest
                let point = from + step * (at / size)
                if var last = part {
                    last.add(point)
                    parts.append(last)
                    part = nil
                } else {
                    part = PathLine(point)
                }
                index += 1
                rest = dash[index % dash.count]
                if index > 1 << 17 { return [path] }
            }
            rest -= size - at
            part?.add(to)
        }
        if let part { parts.append(part) }
        return parts
    }

    private func paint(_ ink: Ink, _ resources: [String: PDFObject]) -> PDFPaint? {
        guard case .pattern = ink.space.kind else { return .solid(ink.color) }
        guard let values = file.dictionary(ink.pattern) else { return nil }
        let matrix = file.matrix(values["Matrix"]) * base
        if let tint, tint.pattern == ink.pattern?.reference, tint.matrix == matrix, tint.color == ink.color { return tint.paint }
        let paint = file.integer(values["PatternType"]) == 2 ? PDFShading(values["Shading"], resources, file)?.paint(matrix, width: canvas.width, height: canvas.height).map(PDFPaint.shade) : file.stream(ink.pattern).flatMap { tiles($0, matrix, ink, resources) }
        if let paint, let pattern = ink.pattern?.reference { tint = Tint(pattern: pattern, matrix: matrix, color: ink.color, paint: paint) }
        return paint
    }

    private func tiles(_ stream: PDFStream, _ matrix: PDFMatrix, _ ink: Ink, _ resources: [String: PDFObject]) -> PDFPaint? {
        guard let box = file.box(stream.dictionary["BBox"]), !box.isEmpty, let back = matrix.inverse, depth < 8 else { return nil }
        var across = abs(file.number(stream.dictionary["XStep"]) ?? box.width), up = abs(file.number(stream.dictionary["YStep"]) ?? box.height)
        if across < 1e-6 { across = box.width }
        if up < 1e-6 { up = box.height }
        let wide = (matrix.a * matrix.a + matrix.b * matrix.b).squareRoot() * across, tall = (matrix.c * matrix.c + matrix.d * matrix.d).squareRoot() * up
        guard wide.isFinite, tall.isFinite else { return nil }
        let width = PDFCheck.nearest(wide.rounded(.up), 1 ... 3000), height = PDFCheck.nearest(tall.rounded(.up), 1 ... 3000)
        guard let cell = PDFCanvas(width: width, height: height, file.budget) else { return nil }
        let scale = PDFPoint(Double(width) / across, Double(height) / up)
        let painter = PDFPainter(file, cell, PDFMatrix(), fonts: findFonts)
        (painter.depth, painter.fonts) = (depth + 1, fonts)
        let data = PDFFilters.data(stream, file) ?? [], own = file.dictionary(stream.dictionary["Resources"]) ?? resources
        let left = PDFCheck.nearest(-((box.width - 1e-6) / across).rounded(.down), -4 ... 0), down = PDFCheck.nearest(-((box.height - 1e-6) / up).rounded(.down), -4 ... 0)
        for row in down ... 0 {
            for column in left ... 0 {
                let place = PDFMatrix(scale.x, 0, 0, scale.y, (Double(column) * across - box.left) * scale.x, (Double(row) * up - box.bottom) * scale.y)
                painter.state = State(matrix: place, clip: cell.whole)
                painter.base = place
                if file.integer(stream.dictionary["PaintType"]) == 2 {
                    painter.state.fill = Ink(color: ink.color)
                    painter.state.stroke = Ink(color: ink.color)
                    painter.isInked = true
                }
                painter.state.clip = cell.clip([box.corners.map { place($0) }], isEvenOdd: false, cell.whole)
                painter.run(data, own)
            }
        }
        let sheet = cell.end()
        return .shade { x, y in
            let point = back(PDFPoint(x, y)), u = (point.x - box.left) / across, v = (point.y - box.bottom) / up
            let column = PDFCheck.nearest((u - u.rounded(.down)) * Double(width), 0 ... width - 1), row = PDFCheck.nearest((v - v.rounded(.down)) * Double(height), 0 ... height - 1)
            let place = (row * width + column) * 4, pixels = sheet.values, alpha = Float(pixels[place + 3])
            guard alpha > 0 else { return PDFColor() }
            return PDFColor(Float(pixels[place]) / alpha, Float(pixels[place + 1]) / alpha, Float(pixels[place + 2]) / alpha, alpha / 255)
        }
    }

    private func shade(_ object: PDFObject?, _ resources: [String: PDFObject]) {
        guard let shading = PDFShading(object, resources, file), let paint = shading.paint(state.matrix, width: canvas.width, height: canvas.height) else { return }
        let clip = state.clip, all = PDFBox(left: Double(clip.left), bottom: Double(clip.top), right: Double(clip.right), top: Double(clip.bottom)).corners
        let area = shading.box.map { $0.corners.map { state.matrix($0) } } ?? all
        canvas.fill([area], isEvenOdd: false, .shade(paint), alpha: state.fillAlpha, blend: state.blend, clip, state.mask)
    }

    private func form(_ stream: PDFStream, _ reference: PDFReference?, _ resources: [String: PDFObject]) {
        guard depth < Self.deepest, reference.map({ openForms.insert($0).inserted }) ?? true else { return }
        defer { if let reference { openForms.remove(reference) } }
        guard let data = PDFFilters.data(stream, file) else { return }
        let outer = state, own = file.dictionary(stream.dictionary["Resources"]) ?? resources
        defer { state = outer }
        state.matrix = file.matrix(stream.dictionary["Matrix"]) * state.matrix
        if let box = file.box(stream.dictionary["BBox"]) { state.clip = canvas.clip([box.corners.map { state.matrix($0) }], isEvenOdd: false, state.clip) }
        guard isTextOnly || !state.clip.isEmpty else { return }
        let group = file.dictionary(stream.dictionary["Group"]).flatMap { file.name($0["S"]) == "Transparency" ? $0 : nil }
        let isApart = group != nil && !isTextOnly && (state.fillAlpha < 1 || state.blend != .normal || state.mask != nil || file.resolve(group?["I"]).flag == true && own["ExtGState"] != nil)
        let parent = base
        base = state.matrix
        defer { base = parent }
        guard isApart, canvas.begin() else { return run(data, own) }
        let look = (state.fillAlpha, state.blend, state.mask, state.clip)
        (state.fillAlpha, state.strokeAlpha, state.blend, state.mask) = (1, 1, .normal, nil)
        run(data, own)
        let layer = canvas.end()
        canvas.lay(layer, alpha: look.0, blend: look.1, PDFClip(left: look.3.left, top: look.3.top, right: look.3.right, bottom: look.3.bottom), look.2)
    }

    private func softMask(_ values: [String: PDFObject], _ resources: [String: PDFObject]) -> PDFSheet<UInt8>? {
        guard let stream = file.stream(values["G"]), let data = PDFFilters.data(stream, file), depth < 12, canvas.begin() else { return nil }
        let outer = state, own = file.dictionary(stream.dictionary["Resources"]) ?? resources, isLight = file.name(values["S"]) == "Luminosity"
        state = State(matrix: file.matrix(stream.dictionary["Matrix"]) * state.matrix, clip: canvas.whole)
        if let box = file.box(stream.dictionary["BBox"]) { state.clip = canvas.clip([box.corners.map { state.matrix($0) }], isEvenOdd: false, state.clip) }
        run(data, own)
        let layer = canvas.end()
        state = outer
        var backdrop: Float = 0
        if isLight, let color = file.numbers(values["BC"]) {
            let space = file.dictionary(stream.dictionary["Group"]).flatMap { PDFColorSpace.read($0["CS"], own, file) } ?? (color.count == 1 ? .gray : color.count == 4 ? .cmyk : .rgb)
            backdrop = PDFBlend.light(space.color(color)) * 255
        }
        let function = values["TR"].flatMap { PDFFunction.read($0, file) }
        let curve = (0 ... 255).map { level in function.map { UInt8(max(0, min(255, (($0([Double(level) / 255]).first ?? 0) * 255).rounded()))) } ?? UInt8(level) }
        guard let hold = file.budget.hold(canvas.width * canvas.height), file.budget.spend(canvas.width * canvas.height, 4) else { return nil }
        var mask = [UInt8](repeating: 0, count: canvas.width * canvas.height)
        let pixels = layer.values
        for index in mask.indices {
            let alpha = Float(pixels[index * 4 + 3])
            let level = isLight ? 0.3 * Float(pixels[index * 4]) + 0.59 * Float(pixels[index * 4 + 1]) + 0.11 * Float(pixels[index * 4 + 2]) + backdrop * (1 - alpha / 255) : alpha
            mask[index] = curve[Int(max(0, min(255, level + 0.5)))]
        }
        return PDFSheet(mask, hold)
    }

    private func inline(_ lexer: inout PDFLexer, _ resources: [String: PDFObject]) {
        var values: [String: PDFObject] = [:], short: [String: PDFObject] = [:]
        while let key = lexer.next() {
            if case .word("ID") = key { break }
            guard let name = key.name, let value = lexer.next() else { return }
            if let long = Self.shortNames[name] { short[long] = value } else { values[name] = value }
        }
        values.merge(short) { $1 }
        lexer.at += 1
        let start = min(lexer.at, lexer.end)
        var end = start, exact = -1
        if values["Filter"] == nil, let width = values["Width"]?.integer, let height = values["Height"]?.integer, width > 0, height > 0, width < 1 << 16, height < 1 << 16 {
            let isStencil = values["ImageMask"]?.flag == true, bits = isStencil ? 1 : values["BitsPerComponent"]?.integer ?? 8
            let count = isStencil ? 1 : PDFColorSpace.read(values["ColorSpace"], resources, file)?.components ?? 1
            end = min(lexer.end, start + (width * count * max(1, min(16, bits)) + 7) / 8 * height)
            exact = end
        }
        while end + 1 < lexer.end {
            if lexer.bytes[end] == 0x45, lexer.bytes[end + 1] == 0x49, end == start || PDFLexer.isSpace(lexer.bytes[end - 1]), end + 2 >= lexer.end || PDFLexer.isSpace(lexer.bytes[end + 2]), exact >= 0 && end < exact + 4 ||
               lexer.bytes[min(end + 2, lexer.end) ..< min(end + 12, lexer.end)].allSatisfy({ PDFLexer.isSpace($0) && $0 != 0 || (32 ... 126).contains($0) }) { break }
            end += 1
        }
        lexer.at = min(lexer.end, end + 2)
        guard hidden == 0, !isTextOnly, let plate = PDFPlate(lexer.bytes[start ..< min(end, lexer.end)], values, resources, file) else { return }
        draw(plate, nil, nil, nil, resources)
    }

    private func image(_ stream: PDFStream, _ reference: PDFReference?, _ resources: [String: PDFObject]) {
        guard !state.clip.isEmpty else { return }
        let factors = steps(file.integer(stream.dictionary["Width"]) ?? 1, file.integer(stream.dictionary["Height"]) ?? 1)
        if let reference, let known = pictures[reference], known.key == [factors.0, factors.1] { return draw(known.picture) }
        guard let plate = PDFPlate(file.plain(stream), stream.dictionary, resources, file) else { return }
        var veil: PDFVeil?, matte: PDFColor?
        if let mask = file.stream(stream.dictionary["SMask"]) ?? file.stream(stream.dictionary["Mask"]), !plate.isStencil, let other = PDFPlate(file.plain(mask), mask.dictionary, resources, file, isGray: true) {
            let factors = steps(other.width, other.height)
            veil = other.veil(across: factors.0, down: factors.1)
            if other.isStencil { veil?.turn() }
            if !other.isStencil, other.width == plate.width, other.height == plate.height, let values = file.numbers(mask.dictionary["Matte"]), values.count == plate.components { matte = plate.space.color(values) * 255 }
        }
        draw(plate, reference, veil, matte, resources)
    }

    private func steps(_ width: Int, _ height: Int) -> (Int, Int) {
        let matrix = state.matrix
        let wide = max(1, (matrix.a * matrix.a + matrix.b * matrix.b).squareRoot()), tall = max(1, (matrix.c * matrix.c + matrix.d * matrix.d).squareRoot())
        return (max(1, Int(min(4096, Double(width) / wide))), max(1, Int(min(4096, Double(height) / tall))))
    }

    private var frame: [PDFPoint] {
        let corners = PDFBox(left: 0, bottom: 0, right: 1, top: 1).corners.map { state.matrix($0) }
        guard abs(state.matrix.b) + abs(state.matrix.c) < 1e-6 || abs(state.matrix.a) + abs(state.matrix.d) < 1e-6 else { return corners }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return PDFBox(left: ((xs.min() ?? 0) + 0.01).rounded(.down), bottom: ((ys.min() ?? 0) + 0.01).rounded(.down), right: ((xs.max() ?? 0) - 0.01).rounded(.up), top: ((ys.max() ?? 0) - 0.01).rounded(.up)).corners
    }

    private func draw(_ plate: PDFPlate, _ reference: PDFReference?, _ veil: PDFVeil?, _ matte: PDFColor?, _ resources: [String: PDFObject]) {
        let factors = steps(plate.width, plate.height)
        if plate.isStencil {
            guard let back = state.matrix.inverse, let paint = paint(state.fill, resources), let shares = plate.veil(across: factors.0, down: factors.1) else { return }
            canvas.fill([frame], isEvenOdd: false, .shade { x, y in
                let point = back(PDFPoint(x, y)), u = max(0, min(0.999999, point.x)), v = max(0, min(0.999999, 1 - point.y))
                var color: PDFColor
                switch paint {
                case let .solid(value): color = value
                case let .shade(shade): color = shade(x, y)
                }
                color.w *= 1 - shares.values[Int(v * Double(shares.height)) * shares.width + Int(u * Double(shares.width))]
                return color
            }, alpha: state.fillAlpha, blend: state.blend, state.clip, state.mask)
            return
        }
        let matrix = state.matrix, across = (matrix.a * matrix.a + matrix.b * matrix.b).squareRoot(), down = (matrix.c * matrix.c + matrix.d * matrix.d).squareRoot()
        let isSmooth = plate.isSmooth || across < Double(plate.width) * 2 && down < Double(plate.height) * 2
        guard let picture = plate.picture(across: factors.0, down: factors.1, mask: veil, matte: matte, isSmooth: isSmooth) else { return }
        if let reference, picture.pixels.count < Self.mostPictures / 4 {
            if pictures.count > 16 || pictures.values.reduce(picture.pixels.count, { $0 + $1.picture.pixels.count }) > Self.mostPictures { pictures = [:] }
            pictures[reference] = ([factors.0, factors.1], picture)
        }
        draw(picture)
    }

    private func draw(_ picture: PDFPicture) {
        guard let back = state.matrix.inverse else { return }
        canvas.fill([frame], isEvenOdd: false, .shade { x, y in
            let point = back(PDFPoint(x, y))
            return picture.color(point.x, 1 - point.y)
        }, alpha: state.fillAlpha, blend: state.blend, state.clip, state.mask)
    }

    private func show(_ bytes: [UInt8]?, _ resources: [String: PDFObject]) {
        guard let bytes, let font = state.font, hidden == 0 else { return }
        var at = 0
        while at < bytes.count, !file.budget.isSpent {
            let letter = font.letter(bytes, &at)
            let size = PDFMatrix(state.size * state.stretch, 0, 0, state.size, 0, state.rise)
            let place = PDFMatrix(1, 0, 0, 1, -letter.origin.x, -letter.origin.y) * size * text * state.matrix
            if isTextOnly {
                add(letter, place)
            } else if font.isPainted {
                if let stream = font.procedure(letter.code), depth < 12, let data = PDFFilters.data(stream, file) {
                    let outer = (state, isInked)
                    state.matrix = font.matrix * place
                    run(data, font.resources ?? resources)
                    (state, isInked) = outer
                }
            } else {
                draw(font.outline(letter.code), place, resources)
            }
            let advance = font.isPainted ? font.matrix.a * letter.advance : letter.advance
            let step = advance * state.size + state.spacing + (letter.isSpace ? state.wordSpacing : 0)
            text = (font.isVertical ? PDFMatrix(1, 0, 0, 1, 0, step) : PDFMatrix(1, 0, 0, 1, step * state.stretch, 0)) * text
        }
    }

    private func draw(_ outline: [PDFContour], _ matrix: PDFMatrix, _ resources: [String: PDFObject]) {
        guard !outline.isEmpty else { return }
        let polygons = canvas.lines(outline, matrix).map(\.points), mode = state.mode
        if [0, 2, 4, 6].contains(mode) { fill(polygons, isEvenOdd: false, state.fill, state.fillAlpha, resources) }
        if [1, 2, 5, 6].contains(mode), let back = state.matrix.inverse {
            let place = matrix * back
            stroke(outline.map { PDFContour(points: $0.points.map { place($0) }, isClosed: true) }, state.matrix, resources)
        }
        if mode > 3, textPoints < PDFCanvas.mostPoints {
            textClip += polygons
            textPoints += polygons.reduce(0) { $0 + $1.count + 4 }
        }
    }

    private func add(_ letter: PDFFont.Letter, _ place: PDFMatrix) {
        guard let value = letter.text, !value.isEmpty, units < 1 << 20 else { return }
        units += value.utf16.count
        pieces.append(Piece(place: PDFPoint(place.x, place.y), end: place(PDFPoint(letter.advance, 0)), size: max(0.1, (place.c * place.c + place.d * place.d).squareRoot()), text: value))
    }

    var string: String {
        var result = "", last: Piece?
        for piece in pieces {
            if let last {
                let step = piece.place - last.end, size = max(piece.size, last.size)
                if abs(piece.place.y - last.place.y) > size * 0.5 || step.x < -size * 2 {
                    if !result.hasSuffix("\n") { result += "\n" }
                } else if step.x > size * 0.2, !result.hasSuffix(" "), piece.text != " " {
                    result += " "
                }
            }
            result += piece.text
            last = piece
        }
        return result
    }
}
