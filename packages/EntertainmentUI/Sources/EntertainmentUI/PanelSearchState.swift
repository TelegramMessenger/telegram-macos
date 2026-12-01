import Foundation

struct PanelSearchRequestTracker<Key: Hashable> {
    struct Request: Equatable {
        let key: Key
        let query: String
        let offset: String
        let generation: Int
    }
    struct Completion {
        let nextOffset: String?
    }
    private var generation = 0
    private var pending: [Key: Request] = [:]
    private var completedOffsets: [Key: Set<String>] = [:]

    mutating func reset(_ key: Key) {
        pending.removeValue(forKey: key)
        completedOffsets.removeValue(forKey: key)
    }

    mutating func clearCompleted(_ key: Key) {
        completedOffsets.removeValue(forKey: key)
    }

    mutating func begin(key: Key, query: String, offset: String) -> Request? {
        guard pending[key] == nil, completedOffsets[key]?.contains(offset) != true else { return nil }
        generation += 1
        let request = Request(key: key, query: query, offset: offset, generation: generation)
        pending[key] = request
        return request
    }

    mutating func finish(_ request: Request, nextOffset: String?) -> Completion? {
        guard pending[request.key] == request else { return nil }
        pending.removeValue(forKey: request.key)
        completedOffsets[request.key, default: []].insert(request.offset)
        let next = nextOffset.flatMap { offset -> String? in
            guard !offset.isEmpty, completedOffsets[request.key]?.contains(offset) != true else { return nil }
            return offset
        }
        return Completion(nextOffset: next)
    }
}

func panelSearchAppendingUnique<Item, Id: Hashable>(_ current: [Item], _ incoming: [Item], id: (Item) -> Id) -> [Item] {
    var seen = Set(current.map(id))
    var result = current
    for item in incoming where seen.insert(id(item)).inserted {
        result.append(item)
    }
    return result
}

struct PanelEmojiSearchIndex {
    private let values: Set<String>
    private let firstScalars: Set<UInt32>
    private let singleFirstScalar: UInt32?

    init(_ values: [String]) {
        self.values = Set(values.map(Self.key))
        self.firstScalars = Set(self.values.compactMap { $0.unicodeScalars.first?.value })
        self.singleFirstScalar = firstScalars.count == 1 ? firstScalars.first : nil
    }

    func contains(_ value: String) -> Bool {
        if let first = value.unicodeScalars.first, !Self.isModifier(first) {
            if let singleFirstScalar = singleFirstScalar {
                guard first.value == singleFirstScalar else { return false }
            } else if !firstScalars.contains(first.value) {
                return false
            }
        }
        return values.contains(value) || values.contains(Self.key(value))
    }

    private static func isModifier(_ scalar: Unicode.Scalar) -> Bool {
        return scalar.value == 0xfe0f || scalar.value == 0xfe0e || (0x1f3fb...0x1f3ff).contains(scalar.value)
    }

    private static func key(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: isModifier) else { return value }
        return String(String.UnicodeScalarView(value.unicodeScalars.filter { !isModifier($0) }))
    }

    static func normalized(_ value: String) -> String {
        return key(value)
    }

    var normalizedValues: Set<String> {
        return self.values
    }

    static func searchTokens(_ values: [String]) -> [String] {
        let zwj: UInt32 = 0x200d
        let presentation = Unicode.Scalar(0xfe0f as UInt32)!
        let tones = (0x1f3fb ... 0x1f3ff).compactMap { Unicode.Scalar($0 as UInt32) }
        var result = Set<String>()
        let make: ([Unicode.Scalar]) -> String = { scalars in
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars)
            return String(view)
        }
        for value in values {
            result.insert(value)
            let base = Array(key(value).unicodeScalars)
            guard !base.isEmpty else {
                continue
            }
            result.insert(make(base))
            let eligible = base.indices.filter { base[$0].value != zwj }
            var presentationSets: [Set<Int>] = [[]]
            for index in eligible {
                presentationSets.append([index])
            }
            presentationSets.append(Set(eligible))
            var tonePlacements: [(Unicode.Scalar, Set<Int>)?] = [nil]
            let personPositions = Set(eligible.filter { $0 == eligible.first || ($0 > 0 && base[$0 - 1].value == zwj) })
            for tone in tones {
                tonePlacements.append((tone, [eligible[0]]))
                tonePlacements.append((tone, personPositions))
            }
            for presentationSet in presentationSets {
                for placement in tonePlacements {
                    var scalars: [Unicode.Scalar] = []
                    for index in base.indices {
                        scalars.append(base[index])
                        if let placement, placement.1.contains(index) {
                            scalars.append(placement.0)
                        } else if presentationSet.contains(index) {
                            scalars.append(presentation)
                        }
                    }
                    result.insert(make(scalars))
                }
            }
        }
        return result.sorted()
    }
}

func panelEmojiDisplayedSections<Section>(isSearching: Bool, isMessageEffects: Bool, browsing: [Section], matching: [Section]) -> [Section] {
    return isSearching && !isMessageEffects ? matching : browsing
}
