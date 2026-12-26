import Foundation

struct LoomCalendarDays {
    private var calendar = Calendar(identifier: .gregorian), offset = 0.0
    private var starts: [Int32: Int] = [:]

    mutating func use(_ calendar: Calendar, offset: Double) {
        guard calendar != self.calendar || offset != self.offset else { return }
        (self.calendar, self.offset, starts) = (calendar, offset, [:])
    }

    mutating func start(of timestamp: Int32) -> Int {
        if let start = starts[timestamp] { return start }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp) - offset)
        let start = Int(calendar.startOfDay(for: date).timeIntervalSince1970)
        starts[timestamp] = start
        return start
    }
}

struct LoomCalendarMonth {
    private let month: Int
    private var calendar: Calendar?, starts: [Int]?

    init(_ month: Int) { self.month = month }

    mutating func dayStarts(in calendar: Calendar) -> [Int]? {
        if calendar != self.calendar { (self.calendar, starts) = (calendar, Self.dayStarts(of: month, in: calendar)) }
        return starts
    }

    private static func dayStarts(of month: Int, in calendar: Calendar) -> [Int]? {
        let monthDate = Date(timeIntervalSince1970: TimeInterval(month))
        guard let firstDay = calendar.date(from: calendar.dateComponents([.year, .month], from: monthDate)),
              let days = calendar.range(of: .day, in: .month, for: firstDay) else { return nil }
        return days.compactMap { day in
            calendar.date(bySetting: .day, value: day, of: firstDay).map { Int(calendar.startOfDay(for: $0).timeIntervalSince1970) }
        }
    }
}
