struct USDReference: Equatable {
    var asset: String = ""
    var primPath: String = ""
}

indirect enum USDValue {
    case none
    case bool(Bool)
    case number(Double)
    case string(String)
    case asset(String)
    case numbers([Double], width: Int)
    case strings([String])
    case references([USDReference])
    case dictionary([String: USDValue])

    var count: Int {
        switch self {
        case let .numbers(values, _): return values.count
        case let .strings(values): return values.count
        case let .references(values): return values.count
        case let .dictionary(values): return values.count
        default: return 1
        }
    }

    var double: Double? {
        switch self {
        case let .number(value): return value
        case let .bool(value): return value ? 1 : 0
        case let .numbers(values, _): return values.count == 1 ? values[0] : nil
        default: return nil
        }
    }

    var flag: Bool? {
        switch self {
        case let .bool(value): return value
        case let .number(value): return value != 0
        case let .string(value): return value == "true"
        default: return nil
        }
    }

    var text: String? {
        switch self {
        case let .string(value), let .asset(value): return value
        case let .strings(values): return values.first
        default: return nil
        }
    }

    var values: [Double]? {
        switch self {
        case let .numbers(values, _): return values
        case let .number(value): return [value]
        default: return nil
        }
    }

    var names: [String] {
        switch self {
        case let .strings(values): return values
        case let .string(value): return [value]
        default: return []
        }
    }
}

struct USDProperty {
    var value: USDValue?
    var samples: [(time: Double, value: USDValue)] = []
    var targets: [String]?
    var isRelationship = false
    var overridesDescendants = false
    var interpolation: String?
    var elementSize: Int?
    var typeName = ""
}

enum USDSpecifier {
    case define, over, abstract
}

struct USDPrimSpec {
    var name: String
    var path: String
    var specifier: USDSpecifier = .over
    var typeName = ""
    var metadata: [String: USDValue] = [:]
    var properties: [String: USDProperty] = [:]
    var children: [Int] = []
    var variants: [String: [String: Int]] = [:]
}

struct USDLayer {
    var metadata: [String: USDValue] = [:]
    var prims: [USDPrimSpec] = [USDPrimSpec(name: "", path: "/", specifier: .define)]

    var childIndex: [Int: [String: Int]] = [:]

    mutating func child(of parent: Int, named name: String, limit: Int) throws -> Int {
        if let existing = childIndex[parent]?[name] {
            return existing
        }
        let base = prims[parent].path
        let index = try add(name: name, path: base == "/" ? "/" + name : base + "/" + name, limit: limit)
        prims[parent].children.append(index)
        childIndex[parent, default: [:]][name] = index
        return index
    }

    mutating func add(name: String, path: String, limit: Int) throws -> Int {
        guard prims.count < limit, path.utf8.count <= USDLayer.maxPathBytes else { throw ModelReaderError.tooComplex }
        prims.append(USDPrimSpec(name: name, path: path))
        return prims.count - 1
    }

    func prim(at path: String) -> Int? {
        var index = 0
        for part in path.split(separator: "/") {
            guard let next = childIndex[index]?[String(part)] else { return nil }
            index = next
        }
        return index
    }

    static let maxPrims = 100_000
    static let maxDepth = 64
    static let maxPathBytes = 1024
}

struct USDBudget {
    var values: Int

    static let standard = USDBudget(values: 1 << 24)

    mutating func take(_ count: Int) throws {
        guard count >= 0, count <= values else { throw ModelReaderError.tooComplex }
        values -= count
    }
}
