import Cocoa
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramTheme
import TGUIKit

public enum CalendarSearchLoomLibrary {
    private static let lowYear = 2013

    static func initialState(current: Date, now: Date = Date()) -> [String: Value] {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let earliestDay = calendar.date(from: DateComponents(year: lowYear, month: 1, day: 1)) ?? today
        func dayAndMonth(_ day: Date) -> Value {
            let month = calendar.dateInterval(of: .month, for: day)?.start ?? day
            return ["day": .int(CalendarPickerDates.timestamp(day)), "month": .int(CalendarPickerDates.timestamp(month))]
        }
        return [
            "initialDates": [
                "requested": dayAndMonth(calendar.startOfDay(for: current)),
                "earliest": dayAndMonth(earliestDay),
                "today": dayAndMonth(today),
            ],
        ]
    }

    static func make(context: any AccountContextProtocol, previewsPeerId: PeerId?) -> (libraries: LoomLibraries, images: LoomImageSource?) {
        let session = CalendarModalLoomLibrary.make(context: context, peerId: previewsPeerId)
        session.libraries.declare(LoomTelegramLibraries.calendarSearch)
        implementDateFunctions(in: session.libraries)
        return session
    }

    static func implementDateFunctions(in libraries: LoomLibraries) {
        libraries.implement("calendarSearch.month") { args in
            guard let month = args.first.flatMap(CalendarPickerDates.date) else { return .null }
            return self.month(month)
        }
        libraries.implement("calendarSearch.monthMenuData") { args in
            guard let month = args.first.flatMap(CalendarPickerDates.date) else { return .null }
            return monthMenuData(month)
        }
        libraries.implement("calendarSearch.clickCount") { _ in
            .int(NSApp.currentEvent?.clickCount ?? 0)
        }
    }

    static func month(_ month: Date, now: Date = Date()) -> Value {
        guard case var .record(record) = CalendarPickerDates(lowYear: lowYear).month(month, now: now) else { return .null }
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        record["title"] = .string(formatter("LLLL yyyy").string(from: start).capitalized)
        let symbols = formatter("EEE").shortStandaloneWeekdaySymbols ?? []
        record["symbols"] = .list(symbols.map(Value.string))
        return .record(record)
    }

    static func monthMenuData(_ month: Date, now: Date = Date()) -> Value {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let lastMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let current = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let maxYear = calendar.component(.year, from: lastMonth)
        let starts = maxYear < lowYear ? [] : (lowYear ... maxYear).flatMap { year in
            (1 ... 12).map { month -> Value in
                let start = calendar.date(from: DateComponents(year: year, month: month, day: 1))
                return start.map { .int(CalendarPickerDates.timestamp($0)) } ?? .null
            }
        }
        let names = formatter("LLLL").standaloneMonthSymbols ?? []
        return [
            "firstYear": .int(lowYear),
            "lastMonth": .int(CalendarPickerDates.timestamp(lastMonth)),
            "selectedMonth": .int(CalendarPickerDates.timestamp(current)),
            "starts": .list(starts),
            "names": .list(names.map { .string($0.capitalized) }),
        ]
    }

    public static func chevron(size: NSSize, color: NSColor, mirror: Bool) -> CGImage? {
        return generateImage(size, rotatedContext: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            if mirror {
                ctx.translateBy(x: size.width, y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.75)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 1, y: 1))
            ctx.addLine(to: CGPoint(x: size.width - 1.5, y: size.height / 2))
            ctx.addLine(to: CGPoint(x: 1, y: size.height - 1))
            ctx.strokePath()
        })
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: appAppearance.language.languageCode)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter
    }
}
