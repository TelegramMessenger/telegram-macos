import Foundation
import FoundationUtils
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import ThemeSettings

private func reverseGeocode(latitude: Double, longitude: Double) -> Signal<PlatformPlace?, NoError> {
    Signal { subscriber in
        guard let coordinate = PlatformCoordinate(latitude: latitude, longitude: longitude) else { subscriber.putNext(nil); subscriber.putCompletion(); return EmptyDisposable }
        let request = Platform.current.geocoder.place(at: coordinate) { subscriber.putNext($0); subscriber.putCompletion() }
        return ActionDisposable { request.cancel() }
    }
}

final class LoomAppDataNight {
    private let manager: AccountManager<TelegramAccountManagerTypes>
    private let modeChanged: (_ system: Bool) -> Void
    private let lookup = MetaDisposable()

    init(_ manager: AccountManager<TelegramAccountManagerTypes>, modeChanged: @escaping (_ system: Bool) -> Void = { _ in }) {
        (self.manager, self.modeChanged) = (manager, modeChanged)
    }

    deinit { lookup.dispose() }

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
        update { [modeChanged] current in
            if mode == "sunrise" { return current.withUpdatedSchedule(.sunrise(latitude: 0, longitude: 0, localizedGeo: nil)) }
            let system = mode == "system"
            if current.systemBased != system { modeChanged(system) }
            return current.withUpdatedSchedule(nil).withUpdatedSystemBased(system)
        }
    }

    func setHours(_ start: Int?, _ end: Int?) {
        update { current in
            if let start, let end {
                return current.withUpdatedSchedule(.timeSensitive(from: Int32(start), to: Int32(end))).withUpdatedSystemBased(false)
            }
            guard case let .timeSensitive(from, to) = current.schedule else { return current }
            return current.withUpdatedSchedule(.timeSensitive(from: start.map(Int32.init) ?? from, to: end.map(Int32.init) ?? to))
        }
    }

    func locate(_ call: LoomCall) {
        call.waiveTimeout()
        let initial = autoNightSettings(accountManager: manager) |> take(1) |> castError(PlatformLocationError.self)
        let request = (combineLatest(initial, Self.place()) |> deliverOnMainQueue).startStandalone(next: { [manager] settings, place in
            _ = updateAutoNightSettingsInteractively(accountManager: manager) { current in
                guard let schedule = settings.schedule, current.schedule == schedule else { return current }
                return current.withUpdatedSchedule(place)
            }.startStandalone()
            call.reply()
        }, error: { _ in call.fail("failed") })
        lookup.set(ActionDisposable {
            request.dispose()
            call.fail("cancelled")
        })
    }

    private func update(_ change: @escaping (AutoNightThemePreferences) -> AutoNightThemePreferences) {
        lookup.set(nil)
        _ = updateAutoNightSettingsInteractively(accountManager: manager, change).startStandalone()
    }

    private static func place() -> Signal<AutoNightSchedule, PlatformLocationError> {
        Signal<PlatformLocationFix, PlatformLocationError> { subscriber in
            let request = Platform.current.location.requestFix(accuracy: .neighborhood) { result in
                switch result {
                case let .success(fix):
                    subscriber.putNext(fix)
                    subscriber.putCompletion()
                case let .failure(error): subscriber.putError(error)
                }
            }
            return ActionDisposable { request.cancel() }
        } |> mapToSignal { fix in
            reverseGeocode(latitude: fix.latitude, longitude: fix.longitude) |> castError(PlatformLocationError.self) |> map {
                AutoNightSchedule.sunrise(latitude: fix.latitude, longitude: fix.longitude, localizedGeo: $0?.city)
            }
        }
    }
}
