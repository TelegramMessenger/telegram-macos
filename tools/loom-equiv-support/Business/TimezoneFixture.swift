import LoomCore
import LoomTelegram
import TelegramCore

public func timezoneFixture(_ items: [TimeZoneList.Item], selected: TimeZoneList.Item, effect: @escaping (String, [Value]) -> Void) -> LoomLibraries {
    let source = BusinessTimezonesLoomLibrary.make(timezones: items, selected: selected)
    let result = BusinessTimezonesLoomLibrary.onResult(timezones: items, selected: selected) {
        effect("selected", [.string($0.id), .string($0.title), .int(Int($0.utcOffset))])
    }
    let ui = LoomLibraries([LoomTelegramLibraries.ui])
    ui.implementAction("ui.done") { args, _ in
        if let zone = args.first { result(zone) }
    }
    return source.merged(with: ui)
}
