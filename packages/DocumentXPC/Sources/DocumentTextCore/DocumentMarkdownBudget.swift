enum DocumentMarkdownRefusal: Error { case tooMuchWork, tooLarge, tooDeep }

struct DocumentMarkdownBudget {
    static let stepsPerByte = 64
    static let minimumSteps = 65_536
    static let maximumDepth = 128
    static let maximumBlocks = 100_000

    let limit: Int
    private(set) var steps = 0

    init(bytes: Int) {
        limit = max(Self.minimumSteps, bytes * Self.stepsPerByte)
    }

    mutating func add(_ count: Int) { steps += count }

    mutating func spend(_ count: Int = 1) throws {
        add(count)
        guard steps <= limit else { throw DocumentMarkdownRefusal.tooMuchWork }
    }
}
