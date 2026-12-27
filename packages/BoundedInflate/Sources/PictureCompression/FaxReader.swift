import TelegramRust

public struct FaxReader {
    public enum Layout: Equatable { case plain, lines(isCompared: Bool), compared }

    private let source: [UInt8]
    private let base: Int
    private let width: Int
    private var position = 0
    public private(set) var usedBytes: Int

    public init(_ source: [UInt8], in range: Range<Int>, width: Int) {
        self.source = range.lowerBound >= 0 && range.upperBound <= source.count && range.lowerBound <= range.upperBound ? Array(source[range]) : []
        self.base = range.lowerBound
        self.width = width
        self.usedBytes = range.lowerBound
    }

    public mutating func skipEnd() {
        guard let out = telegram_fax_skip_end(UInt64(position), source, source.count).bytes, out.count == 16 else { return }
        position = out[0 ..< 8].reversed().reduce(0) { $0 << 8 | Int($1) }
        usedBytes = base + out[8 ..< 16].reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    public mutating func rows(_ count: Int, _ layout: Layout, alignment: Int = 1, isCancelled: () -> Bool) -> [UInt8] {
        guard count > 0, width > 0, let align = UInt8(exactly: alignment) else { return [] }
        if isCancelled() { return [] }
        let scheme: UInt8
        switch layout {
        case .plain: scheme = 0
        case let .lines(isCompared): scheme = isCompared ? 2 : 1
        case .compared: scheme = 3
        }
        var input: [UInt8] = []
        input.reserveCapacity(18 + source.count)
        for value in [UInt64(width), UInt64(count)] {
            for shift in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        input.append(scheme)
        input.append(align)
        input.append(contentsOf: source)
        guard let session = telegram_fax_open(0, input, input.count).object else { return [] }
        defer { _ = loom_bridge_free(session) }
        var state: [UInt8] = [0]
        while telegram_fax_step(session, [], 0, &state, 1) == TELEGRAM_RUST_DONE {
            if state[0] == 0 { break }
            if isCancelled() {
                if state[0] == 1 { return [] }
                break
            }
        }
        guard let taken = telegram_fax_take(session, [], 0).bytes, taken.count >= 8 else { return [] }
        position = taken[0 ..< 8].reversed().reduce(0) { $0 << 8 | Int($1) }
        usedBytes = base + min(source.count, (position + 7) / 8)
        return Array(taken.dropFirst(8))
    }
}
