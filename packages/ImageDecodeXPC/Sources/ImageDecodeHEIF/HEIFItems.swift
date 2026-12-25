import ImageDecodeValidation

struct HEIFItems {
    struct Association {
        let property: Int
        let isEssential: Bool
    }

    struct Reference {
        let kind: UInt32
        let from: Int
        let to: [Int]
    }

    private static let most = ImageDecodeLimits.maximumPropertyNodes

    private(set) var primary = 0
    private(set) var kinds: [Int: UInt32] = [:]
    private(set) var extents: [Int: [Range<Int>]] = [:]
    private(set) var properties: [HEIFBox] = []
    private(set) var associations: [Int: [Association]] = [:]
    private(set) var references: [Reference] = []

    init?(_ bytes: [UInt8], meta: Range<Int>) {
        var header = HEIFFields(bytes, meta)
        guard header.version()?.version == 0, let boxes = HEIFFields.boxes(bytes, header.rest, atMost: Self.most) else { return nil }
        let data = boxes.first { $0.kind == HEIFBox.code("idat") }?.body
        guard ["pitm", "iinf", "iloc", "iprp", "iref"].allSatisfy({ name in boxes.filter { $0.kind == HEIFBox.code(name) }.count <= 1 }) else { return nil }
        for box in boxes {
            var fields = HEIFFields(bytes, box.body)
            let isRead: Bool
            switch box.kind {
            case HEIFBox.code("pitm"): isRead = readPrimary(&fields)
            case HEIFBox.code("iinf"): isRead = readKinds(bytes, &fields)
            case HEIFBox.code("iloc"): isRead = readExtents(&fields, fileSize: bytes.count, data: data)
            case HEIFBox.code("iprp"): isRead = readProperties(bytes, box.body)
            case HEIFBox.code("iref"): isRead = readReferences(bytes, &fields)
            default: isRead = true
            }
            guard isRead else { return nil }
        }
    }

    private mutating func readPrimary(_ fields: inout HEIFFields) -> Bool {
        guard let header = fields.version(), let id = fields.number(header.version == 0 ? 2 : 4) else { return false }
        primary = id
        return true
    }

    private mutating func readKinds(_ bytes: [UInt8], _ fields: inout HEIFFields) -> Bool {
        guard let header = fields.version(), fields.number(header.version == 0 ? 2 : 4) != nil,
              let entries = HEIFFields.boxes(bytes, fields.rest, atMost: Self.most) else { return false }
        for entry in entries where entry.kind == HEIFBox.code("infe") {
            var fields = HEIFFields(bytes, entry.body)
            guard let header = fields.version() else { return false }
            if header.version < 2 { continue }
            guard let id = fields.number(header.version == 2 ? 2 : 4), let protection = fields.number(2), let kind = fields.code() else { return false }
            if protection == 0 { kinds[id] = kind }
        }
        return true
    }

    private mutating func readExtents(_ fields: inout HEIFFields, fileSize: Int, data: Range<Int>?) -> Bool {
        guard let header = fields.version(), header.version <= 2, let sizes = fields.number(2) else { return false }
        let offsetWidth = sizes >> 12, lengthWidth = sizes >> 8 & 15, baseWidth = sizes >> 4 & 15, indexWidth = header.version == 0 ? 0 : sizes & 15
        guard [offsetWidth, lengthWidth, baseWidth, indexWidth].allSatisfy({ [0, 4, 8].contains($0) }),
              let count = fields.number(header.version < 2 ? 2 : 4), count <= Self.most else { return false }
        var total = 0
        for _ in 0 ..< count {
            guard let id = fields.number(header.version < 2 ? 2 : 4), let method = header.version == 0 ? 0 : fields.number(2),
                  let reference = fields.number(2), let base = fields.number(baseWidth), let parts = fields.number(2) else { return false }
            total += parts
            guard total <= Self.most else { return false }
            let area = method & 15 == 0 ? 0 ..< fileSize : method & 15 == 1 ? data : nil
            var ranges: [Range<Int>] = []
            for _ in 0 ..< parts {
                guard fields.number(indexWidth) != nil, let offset = fields.number(offsetWidth), let length = fields.number(lengthWidth) else { return false }
                guard let area = area, length > 0, length <= area.count, base + offset <= area.count - length else { continue }
                let start = area.lowerBound + base + offset
                ranges.append(start ..< start + length)
            }
            if reference == 0, parts > 0, ranges.count == parts { extents[id] = ranges }
        }
        return true
    }

    private mutating func readProperties(_ bytes: [UInt8], _ range: Range<Int>) -> Bool {
        guard let boxes = HEIFFields.boxes(bytes, range, atMost: Self.most) else { return false }
        var entries = 0
        for box in boxes {
            if box.kind == HEIFBox.code("ipco") {
                guard let list = HEIFFields.boxes(bytes, box.body, atMost: Self.most) else { return false }
                properties = list
            } else if box.kind == HEIFBox.code("ipma") {
                var fields = HEIFFields(bytes, box.body)
                guard let header = fields.version(), let count = fields.number(4), count <= Self.most - entries else { return false }
                entries += count
                let width = header.flags & 1 == 0 ? 1 : 2
                for _ in 0 ..< count {
                    guard let id = fields.number(header.version == 0 ? 2 : 4), let links = fields.number(1) else { return false }
                    var list = associations[id] ?? []
                    for _ in 0 ..< links {
                        guard let value = fields.number(width) else { return false }
                        let property = value & (width == 1 ? 0x7f : 0x7fff)
                        if property > 0 { list.append(Association(property: property, isEssential: value >> (width * 8 - 1) != 0)) }
                    }
                    guard list.count <= 64 else { return false }
                    associations[id] = list
                }
            }
        }
        return true
    }

    private mutating func readReferences(_ bytes: [UInt8], _ fields: inout HEIFFields) -> Bool {
        guard let header = fields.version(), header.version <= 1, let boxes = HEIFFields.boxes(bytes, fields.rest, atMost: Self.most) else { return false }
        let width = header.version == 0 ? 2 : 4
        var total = 0
        for box in boxes {
            var fields = HEIFFields(bytes, box.body)
            guard let from = fields.number(width), let count = fields.number(2) else { return false }
            total += count
            guard total <= Self.most else { return false }
            var to: [Int] = []
            for _ in 0 ..< count {
                guard let id = fields.number(width) else { return false }
                to.append(id)
            }
            references.append(Reference(kind: box.kind, from: from, to: to))
        }
        return true
    }
}
