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
        let minDay = calendar.date(from: DateComponents(year: lowYear, month: 1, day: 1)) ?? today
        let day = min(max(calendar.startOfDay(for: current), minDay), today)
        let month = calendar.dateInterval(of: .month, for: day)?.start ?? day
        return [
            "month": .int(CalendarPickerDates.timestamp(month)),
            "selectedDay": .int(CalendarPickerDates.timestamp(day)),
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
        libraries.implement("calendarSearch.monthMenu") { args in
            guard let month = args.first.flatMap(CalendarPickerDates.date) else { return .list([]) }
            return monthMenu(month)
        }
        libraries.implement("calendarSearch.doubleClick") { _ in
            .bool((NSApp.currentEvent?.clickCount ?? 0) > 1)
        }
    }

    static func month(_ month: Date, now: Date = Date()) -> Value {
        guard case var .record(record) = CalendarPickerDates(lowYear: lowYear).month(month, fitsWeeks: true, now: now) else { return .null }
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        record["title"] = .string(formatter("LLLL yyyy").string(from: start).capitalized)
        let symbols = formatter("EEE").shortStandaloneWeekdaySymbols ?? []
        record["weekdays"] = .list((0 ..< 7).map { index in
            .string(symbols.isEmpty ? "" : symbols[(index + 1) % symbols.count].uppercased())
        })
        record["years"] = nil
        record["showsYearMenu"] = nil
        return .record(record)
    }

    static func monthMenu(_ month: Date, now: Date = Date()) -> Value {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: now)
        let lastMonth = calendar.dateInterval(of: .month, for: today)?.start ?? today
        let current = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let names = formatter("LLLL").standaloneMonthSymbols ?? []
        let maxYear = calendar.component(.year, from: lastMonth)
        return .list(stride(from: maxYear, through: lowYear, by: -1).map { year -> Value in
            let months = (0 ..< 12).compactMap { index -> Value? in
                guard let target = calendar.date(from: DateComponents(year: year, month: index + 1, day: 1)), target <= lastMonth else { return nil }
                return [
                    "title": .string(index < names.count ? names[index].capitalized : "\(index + 1)"),
                    "id": .int(CalendarPickerDates.timestamp(target)),
                    "checked": .bool(target == current),
                ]
            }
            return ["title": .string("\(year)"), "items": .list(months)]
        })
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
