import Strings
import Cocoa
import FoundationUtils
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import LoomAppKit; import Colors
import LoomNavigation

public final class Appearance : ValueEquatable {
    public let language: TelegramLocalization
    public var presentation: TelegramPresentationTheme
    public let rightToLeft: Bool
    public init(language: TelegramLocalization, presentation: TelegramPresentationTheme, rightToLeft: Bool = LoomNavigationStage.rightToLeft) {
        self.language = language
        self.presentation = presentation
        self.rightToLeft = rightToLeft
    }
    
    public var languageCode: String {
        return language.baseLanguageCode.replacingOccurrences(of: "-raw", with: "")
    }
    
    public var locale: Locale {
        return Locale(identifier: language.languageCode)
    }
}

extension Appearance {
    public func isValueEqual(to rhs: Appearance) -> Bool {
        return language === rhs.language && presentation === rhs.presentation && rightToLeft == rhs.rightToLeft
    }
}

public var theme: TelegramPresentationTheme {
    if let presentation = presentation as? TelegramPresentationTheme {
        return presentation
    }
    TelegramThemeHooks.shared.setDefaultTheme(nil)
    return presentation as! TelegramPresentationTheme
}


public func generateSettingsIcon(_ icon: CGImage, background: NSColor = .white) -> CGImage {
    generateShapeImage(NSMakeSize(24, 24), fill: .rect(background, inset: 3), icon: icon, placement: .fill)
}

public func monochromeIcon(_ icon: CGImage) -> CGImage {
    let bounds = CGRect(x: 0, y: 0, width: icon.width, height: icon.height)
    guard let context = CGContext(data: nil, width: icon.width, height: icon.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return icon
    }
    context.draw(icon, in: bounds)
    return context.makeImage() ?? icon
}


public var appAppearance:Appearance {
    return Appearance(language: appCurrentLanguage, presentation: theme)
}

final class AppearanceObservers {
    private let currentDay: () -> Int32
    private let notificationCenter: NotificationCenter
    private let observers = Bag<Subscriber<Appearance, NoError>>()
    private var languageSubscription: Disposable?
    private var themeSubscription: Disposable?
    private var directionObserver: NSObjectProtocol?
    private var language: TelegramLocalization?
    private var presentation: TelegramPresentationTheme?
    private var revision = 0
    private let observedDay = Atomic<Int32?>(value: nil)
    private var notifications: [NSObjectProtocol] = []
    private(set) var timer: SwiftSignalKit.Timer?
    private var stopScheduled = false

    init(notificationCenter: NotificationCenter = .default, currentDay: @escaping () -> Int32 = AppearanceObservers.currentDay) {
        self.notificationCenter = notificationCenter
        self.currentDay = currentDay
    }

    deinit {
        languageSubscription?.dispose()
        themeSubscription?.dispose()
        if let directionObserver { notificationCenter.removeObserver(directionObserver) }
        removeClock()
    }

    private static func currentDay() -> Int32 {
        var now: time_t = time_t(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        var timeinfo: tm = tm()
        localtime_r(&now, &timeinfo)
        return timeinfo.tm_year * 1000 + timeinfo.tm_yday
    }

    private func observeDay() {
        _ = observedDay.swap(currentDay())
        guard timer == nil else { return }
        let update: () -> Void = { [weak self, observedDay, currentDay] in
            guard let previous = observedDay.with({ $0 }), previous != currentDay() else { return }
            Queue.mainQueue().async {
                guard let self, self.observedDay.with({ $0 }) == previous else { return }
                let value = self.currentDay()
                guard previous != value else { return }
                _ = self.observedDay.swap(value)
                self.publish()
            }
        }
        let names: [Notification.Name] = [.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange]
        notifications = names.map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { _ in update() }
        }
        let timer = SwiftSignalKit.Timer(timeout: 60.0, repeat: true, completion: update, queue: resourcesQueue)
        self.timer = timer
        timer.start()
    }

    private func removeClock() {
        timer?.invalidate()
        timer = nil
        for token in notifications {
            notificationCenter.removeObserver(token)
        }
        notifications.removeAll()
    }

    private func stopObservingDay() {
        _ = observedDay.swap(nil)
        guard !stopScheduled else { return }
        stopScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stopScheduled = false
            if self.observers.isEmpty {
                self.removeClock()
            }
        }
    }

    func subscribe(_ subscriber: Subscriber<Appearance, NoError>) -> Disposable {
        if Thread.isMainThread {
            return add(subscriber)
        }
        return (Signal(add) |> runOn(.mainQueue())).start(next: subscriber.putNext)
    }

    private func add(_ subscriber: Subscriber<Appearance, NoError>) -> Disposable {
        if observers.isEmpty {
            observeDay()
            languageSubscription = languageSignal.start(next: { [weak self] language in
                guard let self else { return }
                self.language = language
                self.publish()
            })
            themeSubscription = themeSignal.start(next: { [weak self] presentation in
                guard let self else { return }
                self.presentation = presentation
                self.publish()
            })
            directionObserver = notificationCenter.addObserver(forName: LoomNavigationStage.directionDidChange, object: nil, queue: nil) { [weak self] _ in
                Queue.mainQueue().justDispatch {
                    self?.publish()
                }
            }
        }
        let index = observers.add(subscriber)
        if let language, let presentation {
            subscriber.putNext(Appearance(language: language, presentation: presentation))
        }
        return ActionDisposable {
            Queue.mainQueue().async {
                self.observers.remove(index)
                if self.observers.isEmpty {
                    self.stopObservingDay()
                    self.languageSubscription?.dispose()
                    self.languageSubscription = nil
                    self.themeSubscription?.dispose()
                    self.themeSubscription = nil
                    if let observer = self.directionObserver {
                        self.notificationCenter.removeObserver(observer)
                        self.directionObserver = nil
                    }
                    self.language = nil
                    self.presentation = nil
                }
            }
        }
    }

    private func publish() {
        guard let language, let presentation else { return }
        revision &+= 1
        let current = revision
        for observer in observers.copyItems() {
            guard revision == current else { break }
            observer.putNext(Appearance(language: language, presentation: presentation))
        }
    }
}

public let appearanceSignal = Signal(AppearanceObservers().subscribe)

public final class AppearanceWrapperEntry<E>: ValueComparable, ValueEquatable where E: Comparable {
    public let entry: E
    public let appearance: Appearance
    public init(entry: E, appearance: Appearance) {
        self.entry = entry
        self.appearance = appearance
    }

    public func isValueEqual(to rhs: AppearanceWrapperEntry<E>) -> Bool {
        return entry == rhs.entry && appearance == rhs.appearance
    }

    public func isValueLess(than rhs: AppearanceWrapperEntry<E>) -> Bool {
        return entry < rhs.entry
    }
}

