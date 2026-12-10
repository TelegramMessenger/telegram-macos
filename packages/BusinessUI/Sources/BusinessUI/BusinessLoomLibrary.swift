import Cocoa
import TGUIKit
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramContext
import FeatureNavigation
import InputDataUI
import LoomCore

public enum BusinessHoursLoom {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("business.hours") { _, call, update in
            if case let .record(current) = call.current, current["ready"]?.isTruthy == true { return {} }
            guard let context = account(call) else { return {} }
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.BusinessHours(id: context.peerId)) |> deliverOnMainQueue).start(next: { hours in
                update(editable(hours))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("business.timezones") { _, call, update in
            guard let context = account(call) else { return {} }
            let keep = context.engine.accountData.keepCachedTimeZoneListUpdated().start()
            let disposable = (context.engine.accountData.cachedTimeZoneList() |> deliverOnMainQueue).start(next: { list in
                update(zones(list))
            })
            return {
                keep.dispose()
                disposable.dispose()
            }
        }
        libraries.implement("business.schedule") { args in
            guard args.count == 3 else { return .null }
            return schedule(enabled: args[0].isTruthy, timezone: args[1].text, days: args[2].asList ?? [])
        }
        libraries.implement("business.time") { args in
            guard let minutes = args.first?.asInt else { return .null }
            return .string(time(minutes))
        }
        libraries.implementAction("business.save") { args, call in
            guard let context = account(call) else { return }
            _ = context.engine.accountData.updateAccountBusinessHours(businessHours: hours(args.first ?? .null)).start()
        }
        libraries.implementAction("business.pickTimezone") { args, call in
            guard args.count == 2, let context = account(call) else { return }
            let event = args[0].text
            let current = args[1].text
            _ = (context.engine.accountData.cachedTimeZoneList() |> take(1) |> deliverOnMainQueue).start(next: { list in
                guard let items = list?.items, let selected = items.first(where: { $0.id == current }) else { return }
                LoomScreens.open(
                    "business.timezones",
                    context: context,
                    native: ["timezones": items, "selected": selected],
                    presentation: .modal,
                    onResult: BusinessTimezonesLoomLibrary.onResult(timezones: items, selected: selected) { picked in
                        call.send(event, [.string(picked.id)])
                    }
                )
            })
        }
        libraries.implementAction("business.pickHours") { args, call in
            guard args.count == 4, let context = account(call), let from = args[1].asInt, let to = args[2].asInt else { return }
            let event = args[0].text
            AppActions.perform(.featureSelectTimeRange, context, (context.window, option(from), option(to), args[3].text, L.modal.save, L.business.hoursSetOpeningTime, L.business.hoursSetClosingTime, { from, to in
                call.send(event, [.int(Int(from.hours * 60 + from.minutes)), .int(Int(to.hours * 60 + to.minutes))])
            }))
        }
        libraries.implementAction("business.openDay") { args, call in
            guard args.count == 4, let view = call.origin as? NSView, let parent = LoomScreenController.owner(of: view),
                  let context = parent.account as? any AccountContextProtocol else { return }
            let event = args[0].text
            let key = args[1]
            let title = args[3].text
            guard let screen = LoomScreens.controller("business.hours.day", context: context, state: ["day": args[2], "title": .string(title)]) as? LoomScreenController else { return }
            screen.titleText = title
            screen.observe("day") { [weak parent] day in
                parent?.handle(event, [key, day])
            }
            context.bindings.rootNavigation().push(screen)
        }
    }

    private static func account(_ call: LoomCall) -> (any AccountContextProtocol)? {
        (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0)?.account as? any AccountContextProtocol }
    }

    private static func option(_ minutes: Int) -> TimePickerOption {
        TimePickerOption(hours: Int32(minutes / 60), minutes: Int32(minutes % 60))
    }

    static func time(_ minutes: Int) -> String {
        var components = DateComponents()
        components.hour = minutes / 60
        components.minute = minutes % 60
        components.timeZone = TimeZone.current
        guard let date = Calendar.current.date(from: components) else { return "" }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static let closedDay: Value = .record(["open": .bool(false), "hours": .list([])])
    private static let timezoneShape = LoomShape.builder(["id", "offset", "title"])

    private static func editable(_ hours: TelegramBusinessHours?) -> Value {
        var days = Array(repeating: closedDay, count: 7)
        if let hours = hours {
            for (i, day) in hours.splitIntoWeekDays().prefix(7).enumerated() {
                days[i] = dayValue(day)
            }
        }
        return .record([
            "ready": .bool(true),
            "enabled": .bool(hours != nil),
            "timezone": .string(hours?.timezoneId ?? ""),
            "days": .list(days),
            "saved": hours.map(value) ?? .null,
        ])
    }

    private static func dayValue(_ day: TelegramBusinessHours.WeekDay) -> Value {
        switch day {
        case .closed:
            return closedDay
        case .open:
            return .record(["open": .bool(true), "hours": .list([])])
        case let .intervals(intervals):
            return .record(["open": .bool(true), "hours": .list(intervals.enumerated().map { i, interval in
                .record(["id": .int(i), "from": .int(interval.startMinute), "to": .int(interval.endMinute)])
            })])
        }
    }

    private static func zones(_ list: TimeZoneList?) -> Value {
        guard let items = list?.items else {
            return .record(["ready": .bool(false), "items": .list([]), "local": .string("")])
        }
        let offset = TimeZone.current.secondsFromGMT()
        return .record([
            "ready": .bool(true),
            "items": .list(items.map { timezoneShape.make([.string($0.id), .int(Int($0.utcOffset)), .string($0.title)]) }),
            "local": .string(items.first(where: { $0.utcOffset == offset })?.id ?? ""),
        ])
    }

    private static func value(_ hours: TelegramBusinessHours) -> Value {
        .record([
            "timezone": .string(hours.timezoneId),
            "intervals": .list(hours.weeklyTimeIntervals.map { .list([.int($0.startMinute), .int($0.endMinute)]) }),
        ])
    }

    private static func hours(_ value: Value) -> TelegramBusinessHours? {
        guard case let .record(fields) = value, let timezone = fields["timezone"]?.asString else { return nil }
        let intervals: [TelegramBusinessHours.WorkingTimeInterval] = (fields["intervals"]?.asList ?? []).compactMap { interval in
            guard let pair = interval.asList, pair.count == 2, let start = pair[0].asInt, let end = pair[1].asInt else { return nil }
            return .init(startMinute: start, endMinute: end)
        }
        return TelegramBusinessHours(timezoneId: timezone, weeklyTimeIntervals: intervals)
    }

    private static func wrapped(_ range: Range<Int>) -> IndexSet {
        let week = 7 * 24 * 60
        var result = IndexSet()
        if range.upperBound > week {
            if range.lowerBound < week {
                result.insert(integersIn: range.lowerBound ..< week)
            }
            result.insert(integersIn: 0 ..< (range.upperBound - week))
        } else {
            result.insert(integersIn: range)
        }
        return result
    }

    static func schedule(enabled: Bool, timezone: String, days: [Value]) -> Value {
        guard enabled, !timezone.isEmpty else { return .null }
        var intervals: [TelegramBusinessHours.WorkingTimeInterval] = []
        var filled = IndexSet()
        for (i, day) in days.prefix(7).enumerated() {
            guard case let .record(fields) = day, fields["open"]?.isTruthy == true else { continue }
            let dayStart = i * 24 * 60
            let sets: [Range<Int>] = (fields["hours"]?.asList ?? []).compactMap { set in
                guard case let .record(f) = set, let from = f["from"]?.asInt, let to = f["to"]?.asInt, from <= to else { return nil }
                return (dayStart + from) ..< (dayStart + to)
            }
            for range in sets {
                let minutes = wrapped(range)
                if !filled.intersection(minutes).isEmpty {
                    return .string("invalid")
                }
                filled.formUnion(minutes)
                intervals.append(.init(startMinute: range.lowerBound, endMinute: range.upperBound))
            }
            if sets.isEmpty {
                intervals.append(.init(startMinute: dayStart, endMinute: dayStart + 24 * 60))
            }
        }
        var merged: [TelegramBusinessHours.WorkingTimeInterval] = []
        for interval in intervals {
            if let last = merged.last, last.endMinute >= interval.startMinute {
                merged[merged.count - 1] = .init(startMinute: last.startMinute, endMinute: interval.endMinute)
            } else {
                merged.append(interval)
            }
        }
        return value(TelegramBusinessHours(timezoneId: timezone, weeklyTimeIntervals: merged))
    }
}
