enum PDFCheck {
    static let largest = 1 << 40

    static func whole(_ value: Double, _ range: ClosedRange<Int>) -> Int? {
        let value = value.rounded(.towardZero)
        return value >= Double(range.lowerBound) && value <= Double(range.upperBound) ? Int(value) : nil
    }

    static func nearest(_ value: Double, _ range: ClosedRange<Int>) -> Int {
        guard value > Double(range.lowerBound) else { return range.lowerBound }
        return value < Double(range.upperBound) ? Int(value) : range.upperBound
    }

    static func product(_ first: Int, _ others: Int..., most: Int) -> Int? {
        var result = first
        for other in others {
            let (next, isOver) = result.multipliedReportingOverflow(by: other)
            guard !isOver, next <= most else { return nil }
            result = next
        }
        return (0 ... most).contains(result) ? result : nil
    }
}

final class PDFBudget {
    static let page = 1 << 31, mostHeld = 512 << 20
    private static let step = 1 << 22

    private let isCancelled: () -> Bool
    private var held = 0, nextLook: Int
    private(set) var left: Int, data = 512 << 20
    private(set) var isStopped = false
    var isSpent: Bool { left <= 0 }
    var stepMark: Int { nextLook }

    init(_ work: Int, isCancelled: @escaping () -> Bool) { (left, nextLook, self.isCancelled) = (work, work, isCancelled) }

    func sync(left: Int, nextLook: Int, data: Int, isStopped: Bool) {
        (self.left, self.nextLook, self.data, self.isStopped) = (left, nextLook, data, isStopped)
    }

    @discardableResult
    func spend(_ amount: Int, _ times: Int = 1) -> Bool {
        let (cost, isOver) = amount.multipliedReportingOverflow(by: times)
        left = isOver || cost >= left ? 0 : left - max(0, cost)
        if left <= nextLook, !isSpent {
            nextLook = left - Self.step
            if isCancelled() { (left, isStopped) = (0, true) }
        }
        return !isSpent
    }

    func take(_ count: Int) -> Bool {
        guard count <= data else { return false }
        data -= count
        return spend(count)
    }

    func hold(_ count: Int) -> PDFHold? {
        guard count >= 0, count <= Self.mostHeld - held else { return nil }
        held += count
        return PDFHold(count, self)
    }

    fileprivate func free(_ count: Int) { held -= count }
}

final class PDFHold {
    private let count: Int, budget: PDFBudget
    fileprivate init(_ count: Int, _ budget: PDFBudget) { (self.count, self.budget) = (count, budget) }
    deinit { budget.free(count) }
}
