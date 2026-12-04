import Cocoa
import CalendarUtils
import InputDataUI
import LoomCore
import LoomTelegram
import TelegramContext
import TelegramTheme
import TGUIKit

final class CalendarPickerLoomLibrary {
    let environment: LoomUIEnvironment
    let libraries: LoomLibraries
    let state: [String: Value]
    let meta: [String: Value]
    let size: NSSize
    private weak var controller: LoomScreenController?

    private init(environment: LoomUIEnvironment, current: Date, options: CalendarPickerOptions, scale: CGFloat) {
        self.environment = environment
        self.size = NSSize(width: 300, height: options.modalHeight ?? options.height)
        self.state = [
            "month": .int(CalendarPickerDates.timestamp(CalendarUtils.monthDay(1, date: current))),
            "selectedDay": .int(CalendarPickerDates.timestamp(Calendar(identifier: .gregorian).startOfDay(for: current))),
            "height": .double(Double(size.height)),
            "backingScale": .double(Double(scale)),
            "autoclose": .bool(options.autoclose),
        ]
        self.meta = options.modalHeight == nil ? [:] : [
            "presentation": .string("modal"),
            "width": .int(300),
            "height": .double(Double(size.height)),
        ]
        let dates = CalendarPickerDates(lowYear: options.lowYear, canBeNoYear: options.canBeNoYear, onlyFuture: options.onlyFuture, limitedBy: options.limitedBy)
        let libraries = LoomLibraries([LoomTelegramLibraries.calendarPicker])
        libraries.implement("calendarPicker.month") { args in
            guard let month = CalendarPickerDates.date(args[0]) else { return .null }
            return dates.month(month, fitsWeeks: false)
        }
        libraries.implement("calendarPicker.changeYear") { args in
            guard let month = CalendarPickerDates.date(args[0]), let day = CalendarPickerDates.date(args[1]) else { return .null }
            return dates.changeYear(month: month, selectedDay: day, year: args[2].asInt)
        }
        self.libraries = libraries
    }

    static func make(context: any AccountContextProtocol, current: Date, options: CalendarPickerOptions) -> CalendarPickerLoomLibrary? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        return CalendarPickerLoomLibrary(environment: environment, current: current, options: options, scale: context.window.backingScaleFactor)
    }

    func attach(_ controller: ViewController?) {
        guard let screen = controller as? LoomScreenController else { return }
        self.controller = screen
        screen.bar = .init(height: 0)
        screen._frameRect = NSRect(origin: .zero, size: size)
    }

    func selectionHandler(_ select: @escaping (Date) -> Void) -> (Value) -> Void {
        return { result in
            guard let date = CalendarPickerDates.date(result) else { return }
            self.controller?.closePopover()
            if self.meta.isEmpty {
                select(date)
            } else {
                DispatchQueue.main.async { select(date) }
            }
        }
    }
}

struct CalendarPickerDates {
    let lowYear: Int
    var canBeNoYear = false
    var onlyFuture = false
    var limitedBy: Date?

    static func date(_ value: Value) -> Date? {
        value.asInt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    static func timestamp(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970)
    }

    func month(_ month: Date, fitsWeeks: Bool, now: Date = Date()) -> Value {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let currentMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let currentYear = calendar.component(.year, from: today)
        guard let start = calendar.dateInterval(of: .month, for: month)?.start else { return .null }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: appAppearance.language.languageCode)
        formatter.calendar = calendar
        formatter.dateFormat = "LLLL"
        let monthName = formatter.string(from: start)
        formatter.dateFormat = "yyyy"
        let year = calendar.component(.year, from: start)
        let hiddenYear = CalendarUtils.isYearHidden(year)
        let title = monthName + " " + (hiddenYear ? "—" : formatter.string(from: start))

        let symbols = formatter.shortWeekdaySymbols ?? []
        let weekdays = Array(symbols.dropFirst()) + Array(symbols.prefix(1))
        var years: [Value] = []
        if !onlyFuture {
            if canBeNoYear { years.append(["title": "—", "id": .int(CalendarUtils.yearForNoYear)]) }
            if currentYear >= lowYear {
                years += stride(from: currentYear, through: lowYear, by: -1).map { year in
                    ["title": .string(String(year)), "id": .int(year)]
                }
            }
        }

        let monthNumber = calendar.component(.month, from: start)
        let lastFutureMonth = calendar.date(byAdding: .year, value: 1, to: currentMonth) ?? currentMonth
        let previous = onlyFuture ? start > currentMonth : (hiddenYear ? monthNumber > 1 : year > lowYear || (year == lowYear && monthNumber > 1))
        let next = onlyFuture ? start < lastFutureMonth : (hiddenYear ? monthNumber < 12 : start < currentMonth)
        let offset = (calendar.component(.weekday, from: start) + 5) % 7
        let numberOfDays = CalendarUtils.lastDay(ofTheMonth: start)
        let weeks = fitsWeeks ? (offset + numberOfDays + 6) / 7 : 6
        let accessibility = DateFormatter()
        accessibility.dateStyle = .full
        accessibility.timeStyle = .none
        let limit = limitedBy.map { calendar.startOfDay(for: $0) } ?? .distantFuture
        let futureLimit = calendar.date(byAdding: .year, value: 1, to: today) ?? today
        let maximum = min(limit, onlyFuture ? futureLimit : today)
        let rows = (0 ..< weeks).map { week -> Value in
            .list((0 ..< 7).map { column -> Value in
                let number = week * 7 + column - offset + 1
                guard number >= 1, number <= numberOfDays, let date = CalendarUtils.monthDay(number, date: start) else { return .null }
                return [
                    "number": .int(number),
                    "date": .int(Self.timestamp(date)),
                    "title": .string(accessibility.string(from: date)),
                    "enabled": .bool(date <= maximum && (!onlyFuture || date >= today)),
                    "today": .bool(date == today),
                ]
            })
        }

        return [
            "title": .string(title),
            "previous": previous ? .int(Self.timestamp(CalendarUtils.stepMonth(-1, date: start))) : .null,
            "next": next ? .int(Self.timestamp(CalendarUtils.stepMonth(1, date: start))) : .null,
            "weekdays": .list(weekdays.map { .string($0.uppercased()) }),
            "years": .list(years),
            "weeks": .list(rows),
            "showsYearMenu": .bool(!onlyFuture),
        ]
    }

    func changeYear(month: Date, selectedDay: Date, year: Int?, now: Date = Date()) -> Value {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let targetYear = year ?? CalendarUtils.yearForNoYear
        let hidden = CalendarUtils.isYearHidden(targetYear)
        guard !onlyFuture else { return .null }
        if hidden {
            guard canBeNoYear else { return .null }
        } else {
            guard targetYear >= lowYear, targetYear <= calendar.component(.year, from: today) else { return .null }
        }
        let targetMonth: Date = CalendarUtils.year(hidden ? CalendarUtils.yearForNoYear : targetYear, date: month)
        let day = min(calendar.component(.day, from: selectedDay), CalendarUtils.lastDay(ofTheMonth: targetMonth))
        var selected: Date = CalendarUtils.monthDay(day, date: targetMonth)
        if !hidden {
            selected = min(selected, today, limitedBy.map { calendar.startOfDay(for: $0) } ?? today)
        }
        return ["month": .int(Self.timestamp(CalendarUtils.monthDay(1, date: selected))), "day": .int(Self.timestamp(selected))]
    }
}
