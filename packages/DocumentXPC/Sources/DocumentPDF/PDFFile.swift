import Foundation
import TelegramRust

final class PDFFile {
    struct Page {
        let dictionary: [String: PDFObject]
        let resources: [String: PDFObject]
        let box: PDFBox
        let turns: Int, unit: Double
    }

    private static let mostKept = 1 << 16, mostNumbers = 1 << 16, maxInput = 64 << 20
    private static let cmdContinue: UInt8 = 0, cmdPageSize: UInt8 = 1, cmdPage: UInt8 = 2, cmdLoad: UInt8 = 3, cmdPlain: UInt8 = 4
    private static let replyFail: UInt8 = 0, replyCancel: UInt8 = 1, replyUnpack: UInt8 = 2, replyOpened: UInt8 = 3, replyPageSize: UInt8 = 4, replyPage: UInt8 = 5, replyObject: UInt8 = 6, replyBytes: UInt8 = 7

    let bytes: [UInt8]
    let pageCount: Int
    private let handle: UInt64
    private let isEncrypted: Bool, keepsMetadata: Bool
    private let isCancelled: () -> Bool
    private var known: [Int: PDFObject] = [:], cachedPages: [Int: Page] = [:]
    private(set) var trailer: [String: PDFObject] = [:]
    var budget: PDFBudget

    init?(_ data: Data, isCancelled: @escaping () -> Bool) {
        guard !data.isEmpty, data.count <= Self.maxInput else { return nil }
        let bytes = [UInt8](data)
        let budget = PDFBudget(1 << 27 + bytes.count * 12, isCancelled: isCancelled)
        guard let opened = telegram_pdf_open(0, bytes, bytes.count).object else { return nil }
        var owned = opened
        defer { if owned != 0 { _ = loom_bridge_free(owned) } }
        guard let reply = Self.exchange(owned, [Self.cmdContinue], bytes: bytes, budget: budget, isCancelled: isCancelled),
              var reader = PDFWire(reply, bytes), reader.byte() == Self.replyOpened,
              let count = reader.u64(), let flags = reader.byte(),
              reader.syncBudget(budget), let hasRoot = reader.byte() else { return nil }
        var trailer: [String: PDFObject] = [:]
        if hasRoot != 0 {
            guard let root = reader.object() else { return nil }
            trailer["Root"] = root
        }
        guard !budget.isStopped else { return nil }
        self.bytes = bytes
        self.pageCount = Int(count)
        self.handle = opened
        self.isEncrypted = (flags & 1) != 0
        self.keepsMetadata = (flags & 2) != 0
        self.isCancelled = isCancelled
        self.trailer = trailer
        self.budget = budget
        owned = 0
    }

    deinit {
        _ = loom_bridge_free(handle)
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

    func pageSize(at index: Int) -> CGSize? {
        guard index >= 0, index < pageCount else { return nil }
        var req: [UInt8] = [Self.cmdPageSize]
        Self.appendU64(UInt64(index), to: &req)
        guard let reply = Self.exchange(handle, req, bytes: bytes, budget: budget, isCancelled: isCancelled),
              var reader = PDFWire(reply, bytes), reader.byte() == Self.replyPageSize,
              let width = reader.f64(), let height = reader.f64() else { return nil }
        return CGSize(width: width, height: height)
    }

    func page(at index: Int) -> Page? {
        guard index >= 0, index < pageCount, !budget.isSpent, !budget.isStopped else { return nil }
        if let cached = cachedPages[index] { return cached }
        var req: [UInt8] = [Self.cmdPage]
        Self.appendU64(UInt64(index), to: &req)
        Self.appendBudget(budget, to: &req)
        guard let reply = Self.exchange(handle, req, bytes: bytes, budget: budget, isCancelled: isCancelled),
              var reader = PDFWire(reply, bytes), reader.byte() == Self.replyPage,
              let left = reader.f64(), let bottom = reader.f64(), let right = reader.f64(), let top = reader.f64(),
              let turns = reader.byte(), let unit = reader.f64(),
              let dictionary = reader.dictionary(), let resources = reader.dictionary() else { return nil }
        let page = Page(dictionary: dictionary, resources: resources, box: PDFBox(left: left, bottom: bottom, right: right, top: top), turns: Int(turns), unit: unit)
        if cachedPages.count >= 64 { cachedPages.removeAll(keepingCapacity: true) }
        cachedPages[index] = page
        return page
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

    func plain(_ stream: PDFStream) -> ArraySlice<UInt8> {
        guard isEncrypted, let reference = stream.reference, name(stream.dictionary["Type"]) != "XRef" else { return stream.bytes }
        if keepsMetadata, name(stream.dictionary["Type"]) == "Metadata" { return stream.bytes }
        guard !budget.isSpent, !budget.isStopped else { return [] }
        var req: [UInt8] = [Self.cmdPlain]
        Self.appendU64(UInt64(stream.bytes.startIndex), to: &req)
        Self.appendU64(UInt64(stream.bytes.count), to: &req)
        Self.appendU64(UInt64(reference.number), to: &req)
        Self.appendU64(UInt64(reference.generation), to: &req)
        Self.appendBudget(budget, to: &req)
        guard let reply = Self.exchange(handle, req, bytes: bytes, budget: budget, isCancelled: isCancelled),
              var reader = PDFWire(reply, bytes), reader.byte() == Self.replyBytes,
              reader.syncBudget(budget) else { return [] }
        return reply[reader.at...]
    }

    private func load(_ number: Int) -> PDFObject {
        if let object = known[number] { return object }
        guard number >= 0, !budget.isSpent, !budget.isStopped else { return .null }
        var req: [UInt8] = [Self.cmdLoad]
        Self.appendU64(UInt64(number), to: &req)
        Self.appendBudget(budget, to: &req)
        guard let reply = Self.exchange(handle, req, bytes: bytes, budget: budget, isCancelled: isCancelled),
              var reader = PDFWire(reply, bytes), reader.byte() == Self.replyObject,
              reader.syncBudget(budget), let object = reader.object() else { return .null }
        if !budget.isSpent {
            if known.count >= Self.mostKept { known.removeAll(keepingCapacity: true) }
            known[number] = object
        }
        return object
    }

    private static func exchange(_ handle: UInt64, _ initial: [UInt8], bytes: [UInt8], budget: PDFBudget, isCancelled: () -> Bool) -> [UInt8]? {
        var packet = initial
        while true {
            guard let reply = telegram_pdf_step(handle, packet, packet.count).bytes, let tag = reply.first else { return nil }
            switch tag {
            case replyCancel:
                packet = [cmdContinue, isCancelled() ? 1 : 0]
            case replyUnpack:
                guard var reader = PDFWire(reply, bytes), reader.byte() == replyUnpack,
                      let limit = reader.u64(), reader.syncBudget(budget),
                      let filter = reader.string(), var settings = reader.dictionary(), let input = reader.bytes() else { return nil }
                settings["Predictor"] = nil
                let output = PDFFilters.unpack(filter, input, settings, budget, Int(min(limit, UInt64(Int.max))))
                packet = [cmdContinue, output != nil ? 1 : 0]
                appendBudget(budget, to: &packet)
                if let output { packet.append(contentsOf: output) }
            case replyFail:
                return nil
            default:
                return reply
            }
        }
    }

    private static func appendU64(_ value: UInt64, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    private static func appendBudget(_ budget: PDFBudget, to out: inout [UInt8]) {
        appendU64(UInt64(max(0, budget.left)), to: &out)
        appendU64(UInt64(max(0, budget.stepMark)), to: &out)
        appendU64(UInt64(max(0, budget.data)), to: &out)
        out.append(budget.isStopped ? 1 : 0)
    }
}

struct PDFWire {
    private let data: [UInt8]
    private let fileBytes: [UInt8]
    private(set) var at = 0

    init?(_ data: [UInt8], _ fileBytes: [UInt8] = []) {
        (self.data, self.fileBytes) = (data, fileBytes)
    }

    mutating func byte() -> UInt8? {
        guard at < data.count else { return nil }
        defer { at += 1 }
        return data[at]
    }

    mutating func u32() -> UInt32? {
        guard at + 4 <= data.count else { return nil }
        let value = UInt32(data[at]) | (UInt32(data[at + 1]) << 8) | (UInt32(data[at + 2]) << 16) | (UInt32(data[at + 3]) << 24)
        at += 4
        return value
    }

    mutating func u64() -> UInt64? {
        guard at + 8 <= data.count else { return nil }
        var value: UInt64 = 0
        for i in 0 ..< 8 { value |= UInt64(data[at + i]) << (i * 8) }
        at += 8
        return value
    }

    mutating func f64() -> Double? { u64().map(Double.init(bitPattern:)) }

    mutating func bytes() -> [UInt8]? {
        guard let count = u32().map(Int.init), count >= 0, count <= data.count - at else { return nil }
        defer { at += count }
        return Array(data[at ..< at + count])
    }

    mutating func string() -> String? {
        guard let count = u32().map(Int.init), count >= 0, count <= data.count - at else { return nil }
        defer { at += count }
        return String(decoding: data[at ..< at + count], as: UTF8.self)
    }

    mutating func syncBudget(_ budget: PDFBudget) -> Bool {
        guard let left = u64(), let next = u64(), let data = u64(), let stopped = byte() else { return false }
        budget.sync(left: Int(min(left, UInt64(Int.max))), nextLook: Int(min(next, UInt64(Int.max))), data: Int(min(data, UInt64(Int.max))), isStopped: stopped != 0)
        return true
    }

    mutating func dictionary(_ depth: Int = 0) -> [String: PDFObject]? {
        guard depth < 64, let count = u32().map(Int.init) else { return nil }
        var values: [String: PDFObject] = [:]
        values.reserveCapacity(min(count, 64))
        for _ in 0 ..< count {
            guard let key = string(), let value = object(depth + 1) else { return nil }
            values[key] = value
        }
        return values
    }

    mutating func object(_ depth: Int = 0) -> PDFObject? {
        guard depth < 64, let tag = byte() else { return nil }
        switch tag {
        case 0: return .null
        case 1: return .bool(false)
        case 2: return .bool(true)
        case 3: return f64().map(PDFObject.number)
        case 4: return bytes().map(PDFObject.string)
        case 5: return string().map(PDFObject.name)
        case 6: return string().map(PDFObject.word)
        case 7:
            guard let count = u32().map(Int.init) else { return nil }
            var values: [PDFObject] = []
            values.reserveCapacity(min(count, 64))
            for _ in 0 ..< count {
                guard let item = object(depth + 1) else { return nil }
                values.append(item)
            }
            return .array(values)
        case 8: return dictionary(depth + 1).map(PDFObject.dictionary)
        case 9:
            guard let number = u64(), let generation = u64() else { return nil }
            return .reference(PDFReference(number: Int(number), generation: Int(generation)))
        case 10:
            guard let dict = dictionary(depth + 1), let offset = u64().map(Int.init), let length = u64().map(Int.init),
                  let number = u64().map(Int.init), let generation = u64().map(Int.init),
                  offset >= 0, length >= 0, offset <= fileBytes.count, length <= fileBytes.count - offset else { return nil }
            return .stream(PDFStream(dict, fileBytes[offset ..< offset + length], PDFReference(number: number, generation: generation)))
        default: return nil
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
