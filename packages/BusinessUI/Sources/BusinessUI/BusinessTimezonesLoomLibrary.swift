import LoomCore
import LoomTelegram
import TelegramCore

enum BusinessTimezonesLoomLibrary {
    static func make(timezones: [TimeZoneList.Item], selected: TimeZoneList.Item) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.businessTimezones])
        let data: Value = .record([
            "ready": .bool(true),
            "timezones": .list(timezones.map(timezoneValue)),
            "selected": timezoneValue(selected),
        ])
        libraries.implementSource("businessTimezones.state") { _, _, update in
            update(data)
            return {}
        }
        return libraries
    }

    static func onResult(timezones: [TimeZoneList.Item], selected: TimeZoneList.Item, complete: @escaping (TimeZoneList.Item) -> Void) -> (Value) -> Void {
        return { result in
            guard case var .record(fields) = result, fields["utc"]?.asString != nil else { return }
            fields["utc"] = nil
            let model = Value.record(fields)
            if let timezone = timezones.first(where: { timezoneValue($0) == model }) {
                complete(timezone)
            } else if timezoneValue(selected) == model {
                complete(selected)
            }
        }
    }

    private static func timezoneValue(_ timezone: TimeZoneList.Item) -> Value {
        .record(["id": .string(timezone.id), "title": .string(timezone.title), "offset": .int(Int(timezone.utcOffset))])
    }
}
