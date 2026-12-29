import FeatureNavigation
import Foundation
import FoundationUtils
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import ThemeSettings

struct AutoNightMode {
    private static let lookup = MetaDisposable()

    let manager: AccountManager<TelegramAccountManagerTypes>

    static func record(_ settings: AutoNightThemePreferences, at time: Date = Date(), timeZone: TimeZone = .current) -> Value {
        var schedule: Value = .null, sun: Value = .null
        switch settings.schedule {
        case let .sunrise(latitude, longitude, geo):
            schedule = ["kind": "sunrise", "latitude": .double(latitude), "longitude": .double(longitude), "geo": .optionalString(geo)]
            if let times = SunTimes(date: time, timeZone: timeZone, latitude: latitude, longitude: longitude) {
                sun = ["sunset": .int(Int(times.sunset.timeIntervalSince1970)), "sunrise": .int(Int(times.sunrise.timeIntervalSince1970))]
            }
        case let .timeSensitive(from, to): schedule = ["kind": "hours", "from": .int(Int(from)), "to": .int(Int(to))]
        case nil: break
        }
        return ["ready": true, "schedule": schedule, "system": .bool(settings.systemBased), "sun": sun]
    }

    var schedule: AppDataSignal { autoNightSettings(accountManager: manager) |> map { LoomAppDataUpdate(Self.record($0)) } }

    func setMode(_ mode: String) {
        update { current in
            if mode == "sunrise" { return current.with(\.schedule, .sunrise(latitude: 0, longitude: 0, localizedGeo: nil)) }
            let system = mode == "system"
            if current.systemBased != system { system ? sendThemeModeSystem() : sendThemeModeChange(dark: theme.colors.isDark) }
            return current.with(\.schedule, nil).with(\.systemBased, system)
        }
    }

    func setHours(_ start: Int?, _ end: Int?) {
        update { current in
            if let start, let end {
                return current.with(\.schedule, .timeSensitive(from: Int32(start), to: Int32(end))).with(\.systemBased, false)
            }
            guard case let .timeSensitive(from, to) = current.schedule else { return current }
            return current.with(\.schedule, .timeSensitive(from: start.map(Int32.init) ?? from, to: end.map(Int32.init) ?? to))
        }
    }

    func locate(_ call: LoomCall) {
        call.waiveTimeout()
        let request = combineLatest(queue: .mainQueue(), autoNightSettings(accountManager: manager) |> take(1), Self.place()).startStandalone(next: { settings, place in
            guard let place else { return call.fail("failed") }
            _ = updateAutoNightSettingsInteractively(accountManager: manager) { current in
                guard let schedule = settings.schedule, current.schedule == schedule else { return current }
                return current.with(\.schedule, place)
            }.startStandalone()
            call.reply()
        })
        Self.lookup.set(ActionDisposable {
            request.dispose()
            call.fail("cancelled")
        })
    }

    private func update(_ change: @escaping (AutoNightThemePreferences) -> AutoNightThemePreferences) {
        Self.lookup.set(nil)
        _ = updateAutoNightSettingsInteractively(accountManager: manager, change).startStandalone()
    }

    private static func place() -> Signal<AutoNightSchedule?, NoError> {
        requestUserLocation() |> mapToSignal { result in
            guard case let .success(fix) = result else { return .single(nil) }
            return reverseGeocodeLocation(latitude: fix.latitude, longitude: fix.longitude) |> map {
                .sunrise(latitude: fix.latitude, longitude: fix.longitude, localizedGeo: $0?.city)
            }
        }
    }
}
