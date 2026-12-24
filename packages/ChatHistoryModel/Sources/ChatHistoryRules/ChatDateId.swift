import Foundation

final class ChatDateGroupingCache {
    fileprivate struct Boundary {
        let start: Int64
        let end: Int64
        let id: Int64
        func contains(_ timestamp: Int64) -> Bool { timestamp >= start && timestamp < end }
    }

    private let lock = NSLock()
    private let calendarProvider: () -> Calendar
    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var calendar: Calendar
    private var days: [Boundary] = []
    private var months: [Boundary] = []
    private let capacity = 16

    init(calendarProvider: @escaping () -> Calendar = { Calendar.current }, notificationCenter: NotificationCenter = .default) {
        self.calendarProvider = calendarProvider
        self.calendar = calendarProvider()
        self.notificationCenter = notificationCenter
        for name in [Notification.Name.NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            observers.append(notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.invalidate() })
        }
        invalidate()
    }

    deinit { observers.forEach(notificationCenter.removeObserver) }

    private func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        calendar = calendarProvider()
        days.removeAll(keepingCapacity: true)
        months.removeAll(keepingCapacity: true)
    }

    func dayId(for timestamp: Int32) -> Int64 { dayBoundary(for: timestamp).id }

    fileprivate func dayBoundary(for timestamp: Int32) -> Boundary {
        lock.lock()
        defer { lock.unlock() }
        let ts = Int64(timestamp)
        if let boundary = days.reversed().first(where: { $0.contains(ts) }) { return boundary }
        let interval = calendar.dateInterval(of: .day, for: Date(timeIntervalSince1970: TimeInterval(ts)))!
        let start = Int64(interval.start.timeIntervalSince1970)
        if days.count >= capacity { days.removeFirst() }
        let boundary = Boundary(start: start, end: Int64(interval.end.timeIntervalSince1970), id: start)
        days.append(boundary)
        return boundary
    }

    func monthId(for timestamp: Int32) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let ts = Int64(timestamp)
        if let boundary = months.reversed().first(where: { $0.contains(ts) }) { return boundary.id }
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let isGregorian = calendar.identifier == .gregorian || calendar.identifier == .iso8601
        let interval = isGregorian ? calendar.dateInterval(of: .month, for: date)! : nil
        let startMonth = interval?.start ?? calendar.date(from: calendar.dateComponents([.era, .year, .month], from: date))!
        let id = Int64(calendar.date(byAdding: DateComponents(month: 1, day: -1), to: startMonth)!.timeIntervalSince1970)
        guard let interval else { return id }
        if months.count >= capacity { months.removeFirst() }
        months.append(Boundary(start: Int64(interval.start.timeIntervalSince1970), end: Int64(interval.end.timeIntervalSince1970), id: id))
        return id
    }
}

private let chatDateGroupingCache = ChatDateGroupingCache()

public struct ChatHistoryDayLookup {
    private var primary: ChatDateGroupingCache.Boundary?
    private var secondary: ChatDateGroupingCache.Boundary?

    public init() {}

    public mutating func id(for timestamp: Int32) -> Int64 {
        let value = Int64(timestamp)
        if let primary, primary.contains(value) { return primary.id }
        if let secondary, secondary.contains(value) {
            swap(&self.primary, &self.secondary)
            return secondary.id
        }
        let boundary = chatDateGroupingCache.dayBoundary(for: timestamp)
        secondary = primary
        primary = boundary
        return boundary.id
    }
}

public func chatDateId(for timestamp: Int32) -> Int64 { chatDateGroupingCache.dayId(for: timestamp) }
public func mediaDateId(for timestamp: Int32) -> Int64 { chatDateGroupingCache.monthId(for: timestamp) }
