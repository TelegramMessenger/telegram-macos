import Foundation
import PlatformServices
import ColorPalette
import SwiftSignalKit
import ThemeSettings

public func isSolarNight(at time: Date, sunrise: Date, sunset: Date, timeZone: TimeZone) -> Bool {
    guard sunrise != sunset else { return true }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    func localSecond(_ date: Date) -> Int {
        let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (clock.hour ?? 0) * 3600 + (clock.minute ?? 0) * 60 + (clock.second ?? 0)
    }

    let start = localSecond(sunset)
    let end = localSecond(sunrise)
    let now = localSecond(time)
    if start > end {
        return now >= start || now <= end
    }
    return start < end && now >= start && now <= end
}

public func automaticThemeUpdates(preferences: Signal<AutoNightThemePreferences, NoError>, appearanceChanges: Signal<Bool, NoError>, ticks: Signal<Void, NoError>) -> Signal<AutoNightThemePreferences, NoError> {
    combineLatest(queue: .mainQueue(), preferences, appearanceChanges) |> mapToSignal { preference, _ in
        guard preference.schedule != nil || preference.systemBased else { return .complete() }
        if case .sunrise(0, 0, nil)? = preference.schedule {
            return .complete()
        }
        let ticker = Signal<Void, NoError>.single(()) |> then(ticks)
        return ticker |> map { preference }
    }
}

public func resolvedThemeInputs(settings: Signal<ThemePaletteSettings, NoError>, backingScale: Signal<CGFloat, NoError>, systemColors: Signal<ColorPalette, NoError>) -> Signal<(ThemePaletteSettings, CGFloat), NoError> {
    Signal { subscriber in
        let subscriptions = DisposableSet()
        let colors = MetaDisposable()
        subscriptions.add(colors)
        var current: ThemePaletteSettings?
        var scale: CGFloat?
        var snapshot: ColorPalette?
        var observingColors = false
        var usesSystemColors = false

        func publish() {
            guard let current, let scale else { return }
            if usesSystemColors {
                guard let snapshot else { return }
                subscriber.putNext((current.withUpdatedPalette(snapshot), scale))
            } else {
                subscriber.putNext((current, scale))
            }
        }

        subscriptions.add((backingScale |> deliverOnMainQueue).start(next: { value in
            scale = value
            publish()
        }))
        subscriptions.add((settings |> deliverOnMainQueue).start(next: { value in
            current = value
            usesSystemColors = value.palette.name == TelegramBuiltinTheme.system.rawValue
            if usesSystemColors && !observingColors {
                observingColors = true
                colors.set((systemColors |> deliverOnMainQueue).start(next: { palette in
                    snapshot = palette
                    if usesSystemColors {
                        publish()
                    }
                }))
            } else {
                publish()
            }
        }))
        return subscriptions
    }
}

public func systemThemeColorsSignal() -> Signal<ColorPalette, NoError> {
    return systemThemeColorsSignal(notificationCenter: .default, application: Platform.current.application, palette: {
        systemPalette.withUpdatedName(systemPalette.name)
    })
}

func systemThemeColorsSignal(notificationCenter: NotificationCenter, application: PlatformApplication?, palette: @escaping () -> ColorPalette) -> Signal<ColorPalette, NoError> {
    return Signal { subscriber in
        assert(Thread.isMainThread)
        let disposed = Atomic<Bool>(value: false)
        let scheduled = Atomic<Bool>(value: false)
        let update: () -> Void = {
            if scheduled.swap(true) {
                return
            }
            DispatchQueue.main.async {
                _ = scheduled.swap(false)
                if !disposed.with({ $0 }) {
                    subscriber.putNext(palette())
                }
            }
        }
        let observer = application.map { notificationCenter.addObserver(forName: $0.notification(.didChangeSystemColors), object: nil, queue: .main) { _ in update() } }
        let appearanceObservation = application?.observeAppearance(update)
        subscriber.putNext(palette())
        return ActionDisposable {
            _ = disposed.swap(true)
            observer.map(notificationCenter.removeObserver)
            appearanceObservation?.cancel()
        }
    } |> distinctUntilChanged
}
