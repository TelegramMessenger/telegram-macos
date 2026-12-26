import SwiftSignalKit
import TelegramContext
import TelegramCore

let newsFeedAppConfigurationKey = "news_feed"

public enum NewsFeedAccess: String {
    case enabled
    case premium
    case disabled
}

func newsFeedAccess(appConfiguration: AppConfiguration) -> NewsFeedAccess? {
    guard let data = appConfiguration.data, let value = data[newsFeedAppConfigurationKey] as? String else {
        return nil
    }
    return NewsFeedAccess(rawValue: value)
}

public enum NewsFeedAvailability: Equatable {
    case available
    case needsPremium
    case unavailable
}

public func newsFeedAvailability(appConfiguration: AppConfiguration, isPremium: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> NewsFeedAvailability {
    guard apiIsAvailable else {
        return .unavailable
    }
    switch newsFeedAccess(appConfiguration: appConfiguration) {
    case .enabled:
        return .available
    case .premium:
        return isPremium ? .available : .needsPremium
    case .disabled, nil:
        return .unavailable
    }
}

func isNewsFeedEnabled(appConfiguration: AppConfiguration, isPremium: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    return newsFeedAvailability(appConfiguration: appConfiguration, isPremium: isPremium, apiIsAvailable: apiIsAvailable) == .available
}

func newsFeedEnabled(engine: TelegramEngine, peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
    let premium = engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> map { $0?.isPremium ?? false }
    |> distinctUntilChanged
    return combineLatest(engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()), premium)
    |> map { config, isPremium in isNewsFeedEnabled(appConfiguration: config, isPremium: isPremium) }
    |> distinctUntilChanged
}

struct NewsFeedAccessGate {
    enum Action: Equatable {
        case preload
        case retryForYou
        case retryAdded
    }

    private(set) var isEnabled: Bool?
    private(set) var isPreloadRequested = false
    private(set) var didPreload = false

    mutating func beginPreload(fallback: () -> Bool) -> Bool {
        isPreloadRequested = true
        guard !didPreload, isEnabled ?? fallback() else {
            return false
        }
        didPreload = true
        return true
    }

    mutating func update(_ isEnabled: Bool, forYouFailed: Bool, addedFailed: Bool) -> [Action] {
        let regained = self.isEnabled == false && isEnabled
        self.isEnabled = isEnabled
        guard isEnabled else {
            return []
        }
        if !didPreload {
            guard isPreloadRequested else {
                return []
            }
            didPreload = true
            return [.preload]
        }
        guard regained else {
            return []
        }
        var actions: [Action] = []
        if forYouFailed {
            actions.append(.retryForYou)
        }
        if addedFailed {
            actions.append(.retryAdded)
        }
        return actions
    }
}

struct NewsFeedAccessEffects {
    let startFeeds: () -> Void
    let retryForYou: () -> Void
    let retryAdded: () -> Void
}

final class NewsFeedAccessCoordinator {
    private var gate = NewsFeedAccessGate()
    private let effects: NewsFeedAccessEffects

    init(effects: NewsFeedAccessEffects) {
        self.effects = effects
    }

    func update(_ isEnabled: Bool, forYouFailed: Bool, addedFailed: Bool) {
        for action in gate.update(isEnabled, forYouFailed: forYouFailed, addedFailed: addedFailed) {
            switch action {
            case .preload:
                effects.startFeeds()
            case .retryForYou:
                effects.retryForYou()
            case .retryAdded:
                effects.retryAdded()
            }
        }
    }

    func preload(fallback: () -> Bool) {
        if gate.beginPreload(fallback: fallback) {
            effects.startFeeds()
        }
    }
}

public func isNewsFeedEnabled(context: any AccountContextProtocol) -> Bool {
    return isNewsFeedEnabled(appConfiguration: context.appConfiguration, isPremium: context.isPremium)
}

public func newsFeedEnabled(context: any AccountContextProtocol) -> Signal<Bool, NoError> {
    let live = newsFeedEnabled(engine: context.engine, peerId: context.peerId)
    let current: Signal<Bool, NoError> = deferred {
        return .single(isNewsFeedEnabled(context: context))
    }
    return (current |> then(live))
    |> distinctUntilChanged
}
