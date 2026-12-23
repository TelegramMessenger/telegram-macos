public struct PinnedPreviewSource<Source: AnyObject> {
    private weak var source: Source?
    private var scale = 0.0

    public init() {}

    public mutating func replace(with next: Source, scale nextScale: Double) -> Bool {
        guard source !== next || scale != nextScale else { return false }
        source = next
        scale = nextScale
        return true
    }
}

public struct PinnedPreviewParts<Key: Hashable, Part: AnyObject> {
    public private(set) var current: [Key: Part] = [:]

    public init() {}

    public mutating func replace(with next: [Key: Part]) -> [Part] {
        let retired = current.filter { next[$0.key] !== $0.value }.map(\.value)
        current = next
        return retired
    }
}
