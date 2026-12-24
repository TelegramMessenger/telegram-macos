import Foundation
import TelegramCore

public extension TelegramBirthday {
    internal static let yearForNoYear = 4

    var dateForPicker: Date? {
        let calendar = Calendar(identifier: .gregorian)
        let year = self.year.map(Int.init) ?? TelegramBirthday.yearForNoYear
        guard let date = calendar.date(from: DateComponents(year: year, month: Int(month), day: Int(day))) else { return nil }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return components.year == year && components.month == Int(month) && components.day == Int(day) ? date : nil
    }

    private func matchesRelativeDay(_ offset: Int) -> Bool {
        let calendar = Calendar(identifier: .gregorian)
        guard let target = offset == 0 ? Date() : calendar.date(byAdding: .day, value: offset, to: Date()) else { return false }
        return day == calendar.component(.day, from: target) && month == calendar.component(.month, from: target)
    }

    var isToday: Bool { matchesRelativeDay(0) }
    func isTomorrow() -> Bool { matchesRelativeDay(1) }
    func isYesterday() -> Bool { matchesRelativeDay(-1) }

    func yearsSince() -> Int? {
        guard year != nil, let fromDate = dateForPicker else { return nil }
        return Calendar(identifier: .gregorian).dateComponents([.year], from: fromDate, to: Date()).year
    }

    var isEligble: Bool { isToday || isTomorrow() || isYesterday() }
}

public extension Date {
    var birthday: TelegramBirthday {
        let calendar = Calendar(identifier: .gregorian)
        let year = calendar.component(.year, from: self)
        return TelegramBirthday(day: Int32(calendar.component(.day, from: self)), month: Int32(calendar.component(.month, from: self)), year: [1, TelegramBirthday.yearForNoYear].contains(year) ? nil : Int32(year))
    }
}
