import Foundation
import Localization
import SwiftSignalKit
import TelegramCore

public final class AccountCloudThemes {
    private let themes = LatestValue<[TelegramTheme]>()
    private var source: Int? = 0
    private var subscription: Disposable?

    public init() {}

    deinit {
        subscription?.dispose()
    }

    public func observe(_ updates: Signal<[TelegramTheme], NoError>) {
        let id = themes.locked { () -> Int? in
            source = source.map { $0 + 1 }
            return source
        }
        guard let id else { return }
        let next = updates.start(next: { [weak self] updated in
            guard let self else { return }
            themes.publish { self.source == id && $0 != updated ? updated : nil }
        })
        let ended = themes.locked { () -> Disposable? in
            guard source == id else { return next }
            defer { subscription = next }
            return subscription
        }
        ended?.dispose()
    }

    public func clear() {
        var ended: Disposable?
        themes.publish(closing: true) { _ in
            (ended, subscription) = (subscription, nil)
            defer { source = nil }
            return source == nil ? nil : []
        }
        ended?.dispose()
    }

    public func get() -> Signal<[TelegramTheme], NoError> {
        Signal { [themes] subscriber in
            if Thread.isMainThread { return themes.subscribe(subscriber) }
            return (Signal(themes.subscribe) |> runOn(.mainQueue())).start(next: subscriber.putNext)
        }
    }
}
