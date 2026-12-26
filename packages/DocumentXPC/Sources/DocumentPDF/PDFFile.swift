import Foundation

final class PDFFile {
    struct Page {
        let dictionary: [String: PDFObject]
        let resources: [String: PDFObject]
        let box: PDFBox
        let turns: Int, unit: Double
    }

    private enum Entry { case place(Int, generation: Int), packed(stream: Int, index: Int), free }

    private static let mostPages = 100_000, mostObjects = 1 << 22, mostKept = 1 << 16, mostItems = 1 << 21, mostNumbers = 1 << 16, mostPageItems = 1 << 22, deepest = 32

    let bytes: [UInt8]
    private var entries: [Int: Entry] = [:], known: [Int: PDFObject] = [:], opening: Set<Int> = [], packs: [Int: [Int: PDFObject]] = [:]
    private var base = 0, isRepaired = false, cipher: PDFCipher?, items = 0, nodes = 0, pageItems = 0
    private(set) var trailer: [String: PDFObject] = [:]
    private(set) var pages: [Page] = []
    var budget: PDFBudget

    init?(_ data: Data, isCancelled: @escaping () -> Bool) {
        bytes = [UInt8](data)
        budget = PDFBudget(1 << 27 + bytes.count * 12, isCancelled: isCancelled)
        guard let header = Self.find("%PDF-", in: bytes, from: 0, to: min(bytes.count, 4096)) else { return nil }
        base = header
        if !readTables() || !open() {
            repair()
            guard open() else { return nil }
        }
        guard !budget.isStopped else { return nil }
    }

    static func find(_ word: String, in bytes: [UInt8], from start: Int, to end: Int) -> Int? {
        let word = Array(word.utf8), first = word[0]
        var at = max(0, start)
        while at + word.count <= end {
            guard let next = bytes[at ..< end - word.count + 1].firstIndex(of: first) else { return nil }
            if bytes[next ..< next + word.count].elementsEqual(word) { return next }
            at = next + 1
        }
        return nil
    }

    private func open() -> Bool {
        guard let root = dictionary(trailer["Root"]) else { return false }
        if let encryption = dictionary(trailer["Encrypt"]), cipher == nil {
            let id = array(trailer["ID"])?.first.flatMap { resolve($0).string } ?? []
            guard let opened = PDFCipher(encryption.mapValues(resolve), id: id, file: self) else { return false }
            cipher = opened
            (known, packs) = ([:], [:])
        }
        (pages, nodes, pageItems) = ([], 0, 0)
        var seen: Set<PDFReference> = []
        collect(root["Pages"] ?? .null, [:], 0, &seen)
        if pages.isEmpty, isRepaired {
            for number in entries.keys.sorted() where !budget.isSpent && pages.count < Self.mostPages {
                guard let page = dictionary(.reference(PDFReference(number: number, generation: 0))), resolve(page["Type"]).name == "Page" else { continue }
                add(page, page)
            }
        }
        return !pages.isEmpty
    }

    private func collect(_ node: PDFObject, _ inherited: [String: PDFObject], _ depth: Int, _ seen: inout Set<PDFReference>) {
        nodes += 1
        guard depth < 64, pages.count < Self.mostPages, nodes <= Self.mostPages * 2, budget.spend(64) else { return }
        if let reference = node.reference, !seen.insert(reference).inserted { return }
        guard let dictionary = dictionary(node) else { return }
        var attributes = inherited
        for key in ["Resources", "MediaBox", "CropBox", "Rotate"] { if let value = dictionary[key] { attributes[key] = value } }
        if let children = array(dictionary["Kids"]), resolve(dictionary["Type"]).name != "Page" {
            for child in children where nodes <= Self.mostPages * 2 { collect(child, attributes, depth + 1, &seen) }
        } else {
            add(dictionary, attributes)
        }
    }

    private func add(_ page: [String: PDFObject], _ attributes: [String: PDFObject]) {
        let letter = PDFBox(left: 0, bottom: 0, right: 612, top: 792)
        let media = box(attributes["MediaBox"]).flatMap { $0.isEmpty ? nil : $0 } ?? letter
        let crop = box(attributes["CropBox"]).map { $0.meeting(media) }.flatMap { $0.isEmpty ? nil : $0 } ?? media
        let turns = ((resolve(attributes["Rotate"]).integer ?? 0) % 360 + 360) % 360 / 90
        let kept = page.filter { ["Annots", "Contents", "Group"].contains($0.key) }, resources = dictionary(attributes["Resources"]) ?? [:]
        guard pageItems < Self.mostPageItems else { return }
        pageItems += kept.values.reduce(1) { $0 + Self.weight($1) } + resources.values.reduce(0) { $0 + Self.weight($1) }
        pages.append(Page(dictionary: kept, resources: resources, box: crop, turns: turns, unit: max(0.01, min(1000, number(page["UserUnit"]) ?? 1))))
    }

    private static func weight(_ object: PDFObject) -> Int {
        switch object {
        case let .array(values): return values.reduce(1) { $0 + weight($1) }
        case let .dictionary(values): return values.values.reduce(1) { $0 + weight($1) }
        case let .string(value): return 1 + value.count / 24
        default: return 1
        }
    }

    func resolve(_ object: PDFObject?) -> PDFObject {
        var object = object ?? .null
        for _ in 0 ..< 32 {
            guard case let .reference(reference) = object else { return object }
            object = load(reference.number)
        }
        return .null
    }

    func number(_ object: PDFObject?) -> Double? { resolve(object).number.flatMap { $0.isFinite ? $0 : nil } }
    func integer(_ object: PDFObject?) -> Int? { resolve(object).integer }
    func name(_ object: PDFObject?) -> String? { resolve(object).name }

    func array(_ object: PDFObject?) -> [PDFObject]? {
        guard case let .array(values) = resolve(object), budget.spend(values.count, 2) else { return nil }
        return values
    }

    func numbers(_ object: PDFObject?) -> [Double]? { array(object)?.prefix(Self.mostNumbers).map { number($0) ?? 0 } }

    func dictionary(_ object: PDFObject?) -> [String: PDFObject]? {
        switch resolve(object) {
        case let .dictionary(values): return values
        case let .stream(stream): return stream.dictionary
        default: return nil
        }
    }

    func stream(_ object: PDFObject?) -> PDFStream? {
        if case let .stream(stream) = resolve(object) { return stream }
        return nil
    }

    func box(_ object: PDFObject?) -> PDFBox? {
        guard let sides = numbers(object), sides.count >= 4 else { return nil }
        return PDFBox(left: min(sides[0], sides[2]), bottom: min(sides[1], sides[3]), right: max(sides[0], sides[2]), top: max(sides[1], sides[3]))
    }

    func matrix(_ object: PDFObject?) -> PDFMatrix {
        guard let values = numbers(object), values.count >= 6 else { return PDFMatrix() }
        return PDFMatrix(values)
    }

    func isSame(_ first: PDFObject?, _ second: PDFReference) -> Bool { first?.reference == second }

    private func load(_ number: Int) -> PDFObject {
        if let object = known[number] { return object }
        guard let entry = entries[number], opening.count < Self.deepest, !budget.isSpent, opening.insert(number).inserted else { return .null }
        defer { opening.remove(number) }
        var object = PDFObject.null
        switch entry {
        case .free: break
        case let .place(place, generation):
            if let found = read(number, generation, at: place) {
                object = found
            } else if !isRepaired, !budget.isSpent {
                repair()
                if case let .place(place, generation)? = entries[number], let found = read(number, generation, at: place) { object = found }
            }
        case let .packed(stream, _): object = pack(stream)[number] ?? .null
        }
        guard !budget.isSpent else { return object }
        if known.count >= Self.mostKept || items > Self.mostItems { (known, packs, items) = ([:], [:], 0) }
        known[number] = object
        return object
    }

    private func read(_ number: Int, _ generation: Int, at place: Int) -> PDFObject? {
        var lexer = PDFLexer(bytes, at: place, hasReferences: true)
        defer { count(lexer, from: place) }
        guard !budget.isSpent, lexer.integer() == number, let generation = lexer.integer(), case .word("obj")? = lexer.next() else { return nil }
        let reference = PDFReference(number: number, generation: generation)
        guard let object = lexer.next() else { return .null }
        guard case let .dictionary(dictionary) = object else {
            if case .word = object { return .null }
            return decrypted(object, reference)
        }
        lexer.skipSpace()
        guard lexer.starts(with: "stream", at: lexer.at) else { return decrypted(object, reference) }
        var start = lexer.at + 6
        while start < bytes.count, bytes[start] == 32 { start += 1 }
        if start < bytes.count, bytes[start] == 13 { start += 1 }
        if start < bytes.count, bytes[start] == 10 { start += 1 }
        var end = start
        if let length = integer(dictionary["Length"]), length >= 0, length <= bytes.count - start { end = start + length }
        var check = PDFLexer(bytes, at: end)
        check.skipSpace()
        if end == start || !check.starts(with: "endstream", at: check.at) && !check.starts(with: "endobj", at: check.at) {
            let mark = Self.find("endstream", in: bytes, from: start, to: bytes.count)
            end = mark ?? Self.find("endobj", in: bytes, from: start, to: bytes.count) ?? bytes.count
            budget.spend((mark ?? bytes.count) - start)
            if end > start, bytes[end - 1] == 10 { end -= 1 }
            if end > start, bytes[end - 1] == 13 { end -= 1 }
        }
        guard case let .dictionary(values) = decrypted(object, reference) else { return nil }
        return .stream(PDFStream(values, bytes[start ..< end], reference))
    }

    private func count(_ lexer: PDFLexer, from place: Int) {
        items += lexer.made
        budget.spend(lexer.at - place + 64)
        budget.spend(lexer.made, 24)
    }

    private func decrypted(_ object: PDFObject, _ reference: PDFReference) -> PDFObject {
        guard let cipher else { return object }
        switch object {
        case let .string(value): return .string(!budget.spend(value.count + 128, 4) ? [] : cipher.decrypt(value[...], reference, isString: true))
        case let .array(values): return .array(values.map { decrypted($0, reference) })
        case let .dictionary(values): return .dictionary(values.mapValues { decrypted($0, reference) })
        default: return object
        }
    }

    func plain(_ stream: PDFStream) -> ArraySlice<UInt8> {
        guard let cipher, let reference = stream.reference, name(stream.dictionary["Type"]) != "XRef" else { return stream.bytes }
        if cipher.keepsMetadata, name(stream.dictionary["Type"]) == "Metadata" { return stream.bytes }
        return budget.spend(stream.bytes.count, 4) ? cipher.decrypt(stream.bytes, reference, isString: false)[...] : []
    }

    private func pack(_ number: Int) -> [Int: PDFObject] {
        if let objects = packs[number] { return objects }
        packs[number] = [:]
        guard case let .place(place, generation)? = entries[number], case let .stream(stream)? = read(number, generation, at: place),
              let count = integer(stream.dictionary["N"]), let first = integer(stream.dictionary["First"]), count >= 0, count <= Self.mostObjects, first >= 0,
              let data = PDFFilters.data(stream, self) else { return [:] }
        var header = PDFLexer(data, end: first), objects: [Int: PDFObject] = [:]
        let start = items
        for _ in 0 ..< count {
            guard items - start <= Self.mostItems, !budget.isSpent, let number = header.integer(), let offset = header.integer() else { break }
            var lexer = PDFLexer(data, at: first + offset, hasReferences: true)
            let object = lexer.next()
            self.count(lexer, from: first + offset)
            guard let object else { continue }
            if case .word = object { continue }
            objects[number] = object
        }
        packs[number] = objects
        return objects
    }

    private func readTables() -> Bool {
        var at = bytes.count, start: Int?
        while at > max(0, bytes.count - 4096), start == nil {
            at -= 1
            if bytes[at] == 0x73, PDFLexer(bytes).starts(with: "startxref", at: at) { start = at }
        }
        guard let start else { return false }
        var lexer = PDFLexer(bytes, at: start + 9), seen: Set<Int> = []
        guard let first = lexer.integer() else { return false }
        var waiting = [first]
        while let offset = waiting.popLast() {
            guard seen.insert(offset).inserted, seen.count < 4096 else { continue }
            guard let table = readTable(at: offset + base) ?? (base > 0 ? readTable(at: offset) : nil) else { return false }
            trailer.merge(table) { old, _ in old }
            if let previous = table["Prev"]?.integer { waiting.append(previous) }
            if let hybrid = table["XRefStm"]?.integer { waiting.append(hybrid) }
        }
        return trailer["Root"] != nil
    }

    private func readTable(at place: Int) -> [String: PDFObject]? {
        guard place >= 0, place < bytes.count else { return nil }
        var lexer = PDFLexer(bytes, at: place, hasReferences: true)
        defer { count(lexer, from: place) }
        lexer.skipSpace()
        guard !budget.isSpent else { return nil }
        guard lexer.starts(with: "xref", at: lexer.at) else { return readTableStream(at: lexer.at) }
        lexer.at += 4
        while true {
            lexer.skipSpace()
            if lexer.starts(with: "trailer", at: lexer.at) { break }
            guard var first = lexer.integer(), let count = lexer.integer(), count <= Self.mostObjects else { return nil }
            for index in 0 ..< count {
                guard let offset = lexer.integer(), let generation = lexer.integer() else { return nil }
                lexer.skipSpace()
                guard lexer.at < bytes.count else { return nil }
                let isUsed = bytes[lexer.at] == 0x6E
                lexer.at += 1
                if index == 0, !isUsed, first == 1, offset == 0, generation == 65535 { first = 0 }
                add(first + index, isUsed && offset > 0 ? .place(offset + base, generation: generation) : .free)
            }
        }
        lexer.at += 7
        guard case let .dictionary(dictionary)? = lexer.next() else { return nil }
        return dictionary
    }

    private func readTableStream(at place: Int) -> [String: PDFObject]? {
        var lexer = PDFLexer(bytes, at: place)
        guard let number = lexer.integer(), case let .stream(stream)? = read(number, 0, at: place), let widths = numbers(stream.dictionary["W"])?.map({ Int(max(0, min(8, $0))) }), widths.count >= 3,
              let data = PDFFilters.data(stream, self) else { return nil }
        let size = widths[0] + widths[1] + widths[2]
        guard size > 0 else { return nil }
        let sections = numbers(stream.dictionary["Index"])?.map { Int(max(0, min(1e9, $0))) } ?? [0, data.count / size]
        var at = 0
        func field(_ width: Int) -> Int {
            defer { at += width }
            return data[at ..< at + width].reduce(0) { $0 << 8 | Int($1) }
        }
        for section in stride(from: 0, to: sections.count - 1, by: 2) {
            for index in 0 ..< sections[section + 1] {
                guard at + size <= data.count, entries.count < Self.mostObjects else { break }
                let kind = widths[0] == 0 ? 1 : field(widths[0]), first = field(widths[1]), second = field(widths[2])
                guard first >= 0, first < 1 << 48 else { continue }
                switch kind {
                case 1: add(sections[section] + index, .place(first + base, generation: second))
                case 2: add(sections[section] + index, .packed(stream: first, index: second))
                default: add(sections[section] + index, .free)
                }
            }
        }
        return stream.dictionary
    }

    private func add(_ number: Int, _ entry: Entry) {
        if entries[number] == nil, entries.count < Self.mostObjects { entries[number] = entry }
    }

    private func repair() {
        isRepaired = true
        (entries, known, packs, items) = ([:], [:], [:], 0)
        budget.spend(bytes.count)
        var found = trailer, at = 0, packed: [Int] = []
        while at < bytes.count, entries.count < Self.mostObjects, !budget.isSpent {
            let byte = bytes[at]
            let isStart = at == 0 || PDFLexer.isSpace(bytes[at - 1]) || bytes[at - 1] == 0x6A || bytes[at - 1] == 0x3E
            if isStart, (0x30 ... 0x39).contains(byte) {
                var lexer = PDFLexer(bytes, at: at)
                let first = at
                defer { budget.spend(lexer.at - first) }
                if let number = lexer.integer(), lexer.at < bytes.count, PDFLexer.isSpace(bytes[lexer.at]), let generation = lexer.integer(), generation < 65536 {
                    lexer.skipSpace()
                    if lexer.starts(with: "obj", at: lexer.at) {
                        entries[number] = .place(at, generation: generation)
                        at = lexer.at + 3
                        let head = bytes[at ..< min(bytes.count, at + 400)]
                        if head.contains(0x4F), Self.find("/ObjStm", in: bytes, from: head.startIndex, to: head.endIndex) != nil { packed.append(number) }
                        if head.contains(0x58), Self.find("/XRef", in: bytes, from: head.startIndex, to: head.endIndex) != nil {
                            var body = PDFLexer(bytes, at: at, hasReferences: true)
                            if case let .dictionary(values)? = body.next() { found.merge(values) { _, new in new } }
                            budget.spend(body.at - at + body.made * 4)
                        }
                        continue
                    }
                }
                while at < bytes.count, (0x30 ... 0x39).contains(bytes[at]) { at += 1 }
                continue
            }
            if byte == 0x74, isStart, PDFLexer(bytes).starts(with: "trailer", at: at) {
                var lexer = PDFLexer(bytes, at: at + 7, hasReferences: true)
                if case let .dictionary(values)? = lexer.next() { found.merge(values) { _, new in new } }
                budget.spend(lexer.at - at + lexer.made * 4)
                at += 7
                continue
            }
            at += 1
        }
        trailer = found
        for number in packed where !(cipher == nil && trailer["Encrypt"] != nil) {
            for (inner, _) in pack(number) { if entries[inner] == nil { entries[inner] = .packed(stream: number, index: 0) } }
        }
        if dictionary(trailer["Root"])?["Pages"] == nil {
            for number in entries.keys.sorted() where !budget.isSpent {
                let reference = PDFObject.reference(PDFReference(number: number, generation: 0))
                if let values = dictionary(reference), name(values["Type"]) == "Catalog" { trailer["Root"] = reference }
            }
        }
    }
}

struct PDFBox {
    let left: Double, bottom: Double, right: Double, top: Double
    var width: Double { right - left }
    var height: Double { top - bottom }
    var isEmpty: Bool { !(width > 0 && height > 0 && width.isFinite && height.isFinite) }
    var corners: [PDFPoint] { [PDFPoint(left, bottom), PDFPoint(right, bottom), PDFPoint(right, top), PDFPoint(left, top)] }

    func meeting(_ other: PDFBox) -> PDFBox {
        PDFBox(left: max(left, other.left), bottom: max(bottom, other.bottom), right: min(right, other.right), top: min(top, other.top))
    }
}

typealias PDFPoint = SIMD2<Double>

struct PDFMatrix: Equatable {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, x = 0.0, y = 0.0

    init(_ a: Double = 1, _ b: Double = 0, _ c: Double = 0, _ d: Double = 1, _ x: Double = 0, _ y: Double = 0) {
        (self.a, self.b, self.c, self.d, self.x, self.y) = (a, b, c, d, x, y)
    }

    init(_ values: [Double]) { self.init(values[0], values[1], values[2], values[3], values[4], values[5]) }

    var determinant: Double { a * d - b * c }
    var scale: Double { abs(determinant).squareRoot() }

    var inverse: PDFMatrix? {
        let size = determinant
        guard size.isFinite, abs(size) > 1e-18 else { return nil }
        return PDFMatrix(d / size, -b / size, -c / size, a / size, (c * y - d * x) / size, (b * x - a * y) / size)
    }

    func callAsFunction(_ point: PDFPoint) -> PDFPoint { PDFPoint(a * point.x + c * point.y + x, b * point.x + d * point.y + y) }

    func turned(_ point: PDFPoint) -> PDFPoint { PDFPoint(a * point.x + c * point.y, b * point.x + d * point.y) }

    static func * (first: PDFMatrix, second: PDFMatrix) -> PDFMatrix {
        let origin = second(PDFPoint(first.x, first.y))
        return PDFMatrix(first.a * second.a + first.b * second.c, first.a * second.b + first.b * second.d,
                         first.c * second.a + first.d * second.c, first.c * second.b + first.d * second.d, origin.x, origin.y)
    }
}
