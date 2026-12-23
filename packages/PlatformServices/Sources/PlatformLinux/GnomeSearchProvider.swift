import Foundation
import PlatformServices

public struct GnomeSearchIcon: Equatable {
    public let width: Int32
    public let height: Int32
    public let rowStride: Int32
    public let hasAlpha: Bool
    public let bitsPerSample: Int32
    public let channels: Int32
    public let pixels: Data

    init?(_ image: PlatformImage, side: Int) {
        let longest = max(image.width, image.height, side)
        let width = max(1, image.width * side / longest), height = max(1, image.height * side / longest)
        guard let source = image.pixels(width: width, height: height, colorSpace: .sRGB)?.premultipliedRGBA, source.count == width * height * 4 else { return nil }
        var straight = [UInt8](source)
        for start in stride(from: 0, to: straight.count, by: 4) {
            let alpha = Int(straight[start + 3])
            guard alpha > 0, alpha < 255 else { continue }
            for channel in start ..< start + 3 { straight[channel] = UInt8(min(255, (Int(straight[channel]) * 255 + alpha / 2) / alpha)) }
        }
        (self.width, self.height, rowStride) = (Int32(width), Int32(height), Int32(width * 4))
        (hasAlpha, bitsPerSample, channels) = (true, 8, 4)
        pixels = Data(straight)
    }
}

public struct GnomeSearchMeta: Equatable {
    public let id: String
    public let name: String
    public let description: String
    public let icon: GnomeSearchIcon?
}

public enum GnomeSearchCall {
    case initialResultSet(terms: [String], reply: ([String]) -> Void)
    case subsearchResultSet(previous: [String], terms: [String], reply: ([String]) -> Void)
    case resultMetas(ids: [String], reply: ([GnomeSearchMeta]) -> Void)
    case activateResult(id: String, terms: [String])
    case launchSearch(terms: [String])
}

public protocol GnomeSearchBus: AnyObject {
    func observe(_ handler: @escaping (GnomeSearchCall) -> Void) -> PlatformObservation
}

public final class GnomeSearchProvider: PlatformSearchIndex {
    static let wordLimit = 32
    static let textLimit = 1024
    static let resultLimit = 100
    static let iconSide = 64

    private struct Record {
        let meta: GnomeSearchMeta
        let titleWords: [String]
        let detailWords: [String]

        init(_ entry: PlatformSearchEntry, icon: GnomeSearchIcon?) {
            meta = GnomeSearchMeta(id: entry.id, name: GnomeSearchProvider.busText(entry.title), description: GnomeSearchProvider.busText(entry.detail), icon: icon)
            titleWords = GnomeSearchProvider.words(entry.title)
            detailWords = GnomeSearchProvider.words(entry.detail)
        }

        func rank(for query: [String]) -> (foundInDetail: Int, position: Int)? {
            var rank = (foundInDetail: 0, position: 0)
            for word in query {
                func matches(_ candidate: String) -> Bool { candidate.unicodeScalars.starts(with: word.unicodeScalars) }
                if let position = titleWords.firstIndex(where: matches) {
                    rank.position += position
                } else if detailWords.contains(where: matches) {
                    rank.foundInDetail += 1
                } else {
                    return nil
                }
            }
            return rank
        }
    }

    private let lock = NSLock()
    private var records: [String: Record] = [:]
    private var handler: ((PlatformSearchRequest) -> Void)?
    private var observation: PlatformObservation?

    public init(bus: GnomeSearchBus) {
        observation = bus.observe { [weak self] in self?.receive($0) }
    }

    deinit { observation?.cancel() }

    public var onRequest: ((PlatformSearchRequest) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    public func update(_ entries: [PlatformSearchEntry]) {
        var scaled: (image: PlatformImage, icon: GnomeSearchIcon?)?
        let updated = entries.map { entry -> Record in
            if let image = entry.thumbnail, scaled?.image != image { scaled = (image, GnomeSearchIcon(image, side: Self.iconSide)) }
            return Record(entry, icon: entry.thumbnail == nil ? nil : scaled?.icon)
        }
        lock.withLock { updated.forEach { records[$0.meta.id] = $0 } }
    }

    public func remove(ids: [String]) {
        lock.withLock { ids.forEach { records[$0] = nil } }
    }

    private func receive(_ call: GnomeSearchCall) {
        switch call {
        case let .initialResultSet(terms, reply): reply(results(for: terms))
        case let .subsearchResultSet(previous, terms, reply): reply(results(for: terms, within: Set(previous)))
        case let .resultMetas(ids, reply): reply(lock.withLock { ids.prefix(Self.resultLimit).compactMap { records[$0]?.meta } })
        case let .activateResult(id, terms):
            let isKnown = lock.withLock { records[id] != nil }
            onRequest?(isKnown ? .open(id: id, terms: terms) : .search(terms: terms))
        case let .launchSearch(terms): onRequest?(.search(terms: terms))
        }
    }

    private func results(for terms: [String], within previous: Set<String>? = nil) -> [String] {
        guard terms.reduce(0, { $0 + $1.utf8.count }) <= Self.textLimit else { return [] }
        let query = terms.flatMap(Self.words)
        guard (1 ... Self.wordLimit).contains(query.count) else { return [] }
        return lock.withLock {
            let candidates = records.values.filter { previous?.contains($0.meta.id) ?? true }
            let found = candidates.compactMap { record in
                record.rank(for: query).map { ($0.foundInDetail, $0.position, record.meta.name, record.meta.id) }
            }
            return found.sorted(by: <).prefix(Self.resultLimit).map(\.3)
        }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    private static func busText(_ value: String) -> String { value.replacingOccurrences(of: "\0", with: "\u{FFFD}") }
}
