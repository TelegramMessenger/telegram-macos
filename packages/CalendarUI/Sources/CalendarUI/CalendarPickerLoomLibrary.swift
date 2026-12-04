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
            return dates.month(month)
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
        guard let screen = (controller as? LoomScreenController) ?? (controller as? LoomModalController)?.screen else { return }
        self.controller = screen
        installCalendarDayFocus(screen)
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

    func month(_ month: Date, now: Date = Date()) -> Value {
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
        let accessibility = DateFormatter()
        accessibility.locale = formatter.locale
        accessibility.calendar = calendar
        if CalendarUtils.isYearHidden(calendar.component(.year, from: start)) {
            accessibility.setLocalizedDateFormatFromTemplate("MMMMd")
        } else {
            accessibility.dateStyle = .full
        }
        accessibility.timeStyle = .none
        var dayCalendar = calendar
        dayCalendar.locale = .current
        var components = dayCalendar.dateComponents([.year, .month], from: start)
        let days = (0 ..< CalendarUtils.lastDay(ofTheMonth: start)).map { index -> Value in
            components.day = index + 1
            guard let day = dayCalendar.date(from: components) else { return .null }
            return ["date": .int(Self.timestamp(day)), "title": .string(accessibility.string(from: day))]
        }
        return [
            "start": .int(Self.timestamp(start)),
            "monthName": .string(monthName),
            "yearName": .string(formatter.string(from: start)),
            "monthNumber": .int(calendar.component(.month, from: start)),
            "year": .int(calendar.component(.year, from: start)),
            "weekday": .int(calendar.component(.weekday, from: start)),
            "symbols": .list((formatter.shortWeekdaySymbols ?? []).map(Value.string)),
            "days": .list(days),
            "previousMonth": CalendarUtils.stepMonth(-1, date: start).map { .int(Self.timestamp($0)) } ?? .null,
            "nextMonth": CalendarUtils.stepMonth(1, date: start).map { .int(Self.timestamp($0)) } ?? .null,
            "currentMonth": .int(Self.timestamp(currentMonth)),
            "currentYear": .int(currentYear),
            "today": .int(Self.timestamp(today)),
            "nextYearMonth": onlyFuture ? .int(Self.timestamp(calendar.date(byAdding: .year, value: 1, to: currentMonth) ?? currentMonth)) : .null,
            "nextYearDay": onlyFuture ? .int(Self.timestamp(calendar.date(byAdding: .year, value: 1, to: today) ?? today)) : .null,
            "limit": limitedBy.map { .int(Self.timestamp(calendar.startOfDay(for: $0))) } ?? .null,
            "lowYear": .int(lowYear),
            "noYear": .int(CalendarUtils.yearForNoYear),
            "canBeNoYear": .bool(canBeNoYear),
            "onlyFuture": .bool(onlyFuture),
        ]
    }

    func changeYear(month: Date, selectedDay: Date, year: Int?, now: Date = Date()) -> Value {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let currentYear = calendar.component(.year, from: today)
        let requested = year ?? CalendarUtils.yearForNoYear
        let hidden = CalendarUtils.isYearHidden(requested)
        let calendarYear = hidden ? CalendarUtils.yearForNoYear : min(max(requested, lowYear), currentYear)
        guard let targetMonth = CalendarUtils.year(calendarYear, date: month) else { return .null }
        let day = calendar.component(.day, from: selectedDay)
        let lastDay = CalendarUtils.lastDay(ofTheMonth: targetMonth)
        func selection(_ date: Date) -> Value {
            ["month": .int(Self.timestamp(CalendarUtils.monthDay(1, date: date))), "day": .int(Self.timestamp(date))]
        }
        return [
            "dayNumber": .int(day),
            "lastDayNumber": .int(lastDay),
            "candidate": CalendarUtils.monthDay(day, date: targetMonth).map(selection) ?? .null,
            "lastDay": CalendarUtils.monthDay(lastDay, date: targetMonth).map(selection) ?? .null,
            "today": selection(today),
            "limit": limitedBy.map { selection(calendar.startOfDay(for: $0)) } ?? .null,
            "year": .int(requested),
            "noYear": .int(CalendarUtils.yearForNoYear),
            "lowYear": .int(lowYear),
            "currentYear": .int(currentYear),
            "canBeNoYear": .bool(canBeNoYear),
            "onlyFuture": .bool(onlyFuture),
        ]
    }
}
