import SwiftSignalKit
import TelegramContext
import TelegramCore

public let newsFeedAppConfigurationKey = "news_feed"

public enum NewsFeedAccess: Equatable {
    case enabled
    case premium
    case disabled
}

public func newsFeedAccess(appConfiguration: AppConfiguration) -> NewsFeedAccess? {
    guard let data = appConfiguration.data, let value = data[newsFeedAppConfigurationKey] as? String else {
        return nil
    }
    switch value {
    case "enabled":
        return .enabled
    case "premium":
        return .premium
    case "disabled":
        return .disabled
    default:
        return nil
    }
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

public func isNewsFeedEnabled(appConfiguration: AppConfiguration, isPremium: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    return newsFeedAvailability(appConfiguration: appConfiguration, isPremium: isPremium, apiIsAvailable: apiIsAvailable) == .available
}

public func isNewsFeedEnabled(context: any AccountContextProtocol) -> Bool {
    return isNewsFeedEnabled(appConfiguration: context.appConfiguration, isPremium: context.isPremium)
}

public func newsFeedEnabled(context: any AccountContextProtocol) -> Signal<Bool, NoError> {
    let isPremium = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.peerId))
    |> map { peer -> Bool in
        return peer?.isPremium ?? false
    }
    |> distinctUntilChanged
    let live = combineLatest(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App()), isPremium)
    |> map { appConfiguration, isPremium -> Bool in
        return isNewsFeedEnabled(appConfiguration: appConfiguration, isPremium: isPremium)
    }
    let current: Signal<Bool, NoError> = deferred {
        return .single(isNewsFeedEnabled(context: context))
    }
    return (current |> then(live))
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
