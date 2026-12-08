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
            guard case let .record(fields) = result, fields.count == 4, fields["utc"]?.asString != nil,
                  let id = fields["id"]?.asString, let title = fields["title"]?.asString,
                  case let .int(offset)? = fields["offset"] else { return }
            let matches: (TimeZoneList.Item) -> Bool = { item in
                item.id == id && item.title == title && Int(item.utcOffset) == offset
            }
            if let timezone = timezones.first(where: matches) {
                complete(timezone)
            } else if matches(selected) {
                complete(selected)
            }
        }
    }

    private static func timezoneValue(_ timezone: TimeZoneList.Item) -> Value {
        .record(["id": .string(timezone.id), "title": .string(timezone.title), "utcOffset": .int(Int(timezone.utcOffset))])
    }
}
