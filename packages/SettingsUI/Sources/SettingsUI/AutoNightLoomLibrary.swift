import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import EDSunriseSet
import ThemeSettings
import ColorPalette
import Localization
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AlertsUI
import TelegramMediaUtils
import WallpaperUI
import LoomCore
import LoomUI
import LoomTelegram

public enum AutoNightLoomLibrary {
    private final class Holder {
        let location = MetaDisposable()
        var last: (Appearance, AutoNightThemePreferences, [TelegramTheme])?
        var sent: Value?
        deinit {
            location.dispose()
        }
    }

    static let palettes: [ColorPalette] = [nightAccentPalette, systemPalette, monochromeDarkPalette]

    static func cloudKey(_ theme: TelegramTheme) -> String {
        "c\(theme.id)"
    }

    static func settingsRecord(_ settings: AutoNightThemePreferences) -> Value {
        var sunrise = false, from: Int32 = 22, to: Int32 = 9, geo = "", latitude = 0.0, longitude = 0.0
        switch settings.schedule {
        case let .sunrise(lat, lon, localizedGeo):
            sunrise = true
            latitude = lat
            longitude = lon
            geo = localizedGeo ?? ""
        case let .timeSensitive(f, t):
            from = f
            to = t
        case .none:
            break
        }
        let sun = sunrise ? EDSunriseSet(date: Date(), timezone: NSTimeZone.local, latitude: latitude, longitude: longitude) : nil
        return .record([
            "ready": .bool(true),
            "scheduled": .bool(settings.schedule != nil),
            "system": .bool(settings.systemBased),
            "sunrise": .bool(sunrise),
            "from": .int(Int(from)),
            "to": .int(Int(to)),
            "geo": .string(geo),
            "hasSun": .bool(sun != nil),
            "sunset": sun.map { .int(Int($0.sunset.timeIntervalSince1970)) } ?? .null,
            "sunriseAt": sun.map { .int(Int($0.sunrise.timeIntervalSince1970)) } ?? .null,
            "noLatitude": .bool(latitude == 0),
            "noLongitude": .bool(longitude == 0),
        ])
    }

    public static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.autoNight])
        let accountManager = context.sharedContext.accountManager
        let thumbnails = LoomThemeThumbnails(context: context, presentation: theme, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let holder = Holder()

        func update(_ f: @escaping (AutoNightThemePreferences) -> AutoNightThemePreferences) {
            _ = updateAutoNightSettingsInteractively(accountManager: accountManager, f).start()
        }

        libraries.implementSource("autoNight.settings") { _, _, emit in
            let disposable = (autoNightSettings(accountManager: accountManager) |> deliverOnMainQueue).start(next: { settings in
                emit(settingsRecord(settings))
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("autoNight.themes") { _, call, emit in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.images = thumbnails
            }
            func send() {
                guard let (appearance, settings, cloudThemes) = holder.last else { return }
                var cloud = Array(cloudThemes.filter { $0.file != nil }.reversed())
                if let selected = settings.theme.cloud?.cloud, !cloud.contains(where: { $0.id == selected.id }) {
                    cloud.append(selected)
                }
                let sources: [(key: String, source: ThemeSource)] = palettes.map { ($0.name, .local($0, nil)) } + cloud.map { (cloudKey($0), .cloud($0)) }
                thumbnails.update(sources, presentation: appearance.presentation)
                let selected: String
                if let theme = settings.theme.cloud {
                    selected = "c\(theme.cloud.id)"
                } else {
                    selected = palettes.first(where: { $0.parent == settings.theme.local.palette.parent })?.name ?? ""
                }
                let local: [Value] = palettes.map {
                    .record(["id": .string($0.name), "title": .string(localizedString("AppearanceSettings.ColorTheme.\($0.name)")), "image": .string(LoomThemeThumbnails.name($0.name))])
                }
                let remote: [Value] = cloud.map {
                    let key = cloudKey($0)
                    return .record(["id": .string(key), "title": .string($0.title), "image": .string(LoomThemeThumbnails.name(key)), "loading": .bool(!thumbnails.hasThumbnail(key)), "platform": .bool($0.file == nil)])
                }
                let record: Value = .record(["items": .list(local + remote), "selected": .string(selected)])
                guard record != holder.sent else { return }
                holder.sent = record
                emit(record)
            }
            thumbnails.onLoad = { _ in send() }
            let signal = combineLatest(queue: .mainQueue(), appearanceSignal, autoNightSettings(accountManager: accountManager), context.engine.themes.themes(accountManager: accountManager))
            let disposable = signal.start(next: { appearance, settings, cloudThemes in
                holder.last = (appearance, settings, cloudThemes)
                send()
            })
            return {
                disposable.dispose()
                thumbnails.onLoad = nil
                holder.sent = nil
            }
        }

        libraries.implementAction("autoNight.disable") { _, _ in
            let isDark = theme.colors.isDark
            update { current in
                if current.systemBased {
                    sendThemeModeChange(dark: isDark)
                }
                return current.withUpdatedSchedule(nil).withUpdatedSystemBased(false)
            }
        }

        libraries.implementAction("autoNight.schedule") { _, _ in
            update { $0.withUpdatedSchedule(.timeSensitive(from: 22, to: 9)).withUpdatedSystemBased(false) }
        }

        libraries.implementAction("autoNight.system") { _, _ in
            update { current in
                if !current.systemBased {
                    sendThemeModeSystem()
                }
                return current.withUpdatedSchedule(nil).withUpdatedSystemBased(true)
            }
        }

        libraries.implementAction("autoNight.sunrise") { args, _ in
            let on = args.first?.isTruthy ?? false
            update { $0.withUpdatedSchedule(on ? .sunrise(latitude: 0, longitude: 0, localizedGeo: nil) : .timeSensitive(from: 22, to: 9)) }
        }

        func setHour(_ isTo: Bool) -> ([Value], LoomCall) -> Void {
            return { args, _ in
                guard let hour = args.first?.asInt.flatMap(Int32.init(exactly:)), (0 ..< 24).contains(hour) else { return }
                update { current in
                    guard case let .timeSensitive(from, to) = current.schedule else { return current }
                    return current.withUpdatedSchedule(.timeSensitive(from: isTo ? from : hour, to: isTo ? hour : to))
                }
            }
        }
        libraries.implementAction("autoNight.from", setHour(false))
        libraries.implementAction("autoNight.to", setHour(true))

        libraries.implementAction("autoNight.locate") { args, call in
            let event = args.first?.text ?? ""
            let progress = args.count > 1 && args[1].isTruthy
            var signal: Signal<(Double, Double, String?), SettingsUserLocationError> = SettingsNavigationHooks.shared.requestUserLocation() |> map { ($0.latitude, $0.longitude, $0.city) }
            if progress {
                signal = showModalProgress(signal: signal, for: context.window)
            }
            holder.location.set(signal.start(next: { location in
                update { $0.withUpdatedSchedule(.sunrise(latitude: location.0, longitude: location.1, localizedGeo: location.2)) }
                if !event.isEmpty { call.send(event, [.bool(true)]) }
            }, error: { _ in
                if !event.isEmpty { call.send(event, [.bool(false)]) }
            }))
        }

        libraries.implementAction("autoNight.setTheme") { args, _ in
            guard let id = args.first?.text, let source = thumbnails.installSource(id) else { return }
            update { settings in
                switch source {
                case let .local(palette):
                    return settings.withUpdatedTheme(DefaultTheme(local: palette.parent, cloud: nil))
                case let .cloud(theme, cachedData):
                    guard let cached = cachedData else { return settings }
                    return settings.withUpdatedTheme(DefaultTheme(local: cached.palette.parent, cloud: DefaultCloudTheme(cloud: theme, palette: cached.palette, wallpaper: AssociatedWallpaper(cloud: cached.cloudWallpaper, wallpaper: cached.wallpaper))))
                }
            }
        }

        return libraries
    }
}
