import LoomCore

struct FixtureTabs {
    let state: [String: Value]
    let libraries: LoomLibraries
}

struct PeerId {}

protocol AccountContextProtocol {
    var available: Set<String> { get }
}

extension AccountContextProtocol {
    var engine: Set<String> { available }
}

struct FixtureAccount: AccountContextProtocol {
    let available: Set<String>
}

final class ViewController {
    var analyticsContext: AnalyticsContext?
}

struct AnalyticsContext {
    struct Scope { let isValid = true }
    var isExcluded: Bool { false }
    var scope: Scope? { nil }
    func beginPresentation() -> Self { self }
    func end() {}
}

struct Analytics {
    static let shared = Analytics()
    func unresolvedContext() -> AnalyticsContext { AnalyticsContext() }
    func captureContext(engine: Set<String>, peerId: PeerId, inherited: AnalyticsContext) -> AnalyticsContext { inherited }
}

func ChannelStatsViewController(_ context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext) -> ViewController? {
    context.available.contains("statistics") ? ViewController() : nil
}

func GroupStatsViewController(_ context: any AccountContextProtocol, peerId: PeerId, analyticsContext: AnalyticsContext) -> ViewController? {
    context.available.contains("statistics") ? ViewController() : nil
}

enum LoomScreens {
    static func controller(_ id: String, context: any AccountContextProtocol, native: [String: Any]) -> ViewController? {
        context.available.contains(id == "channel.booststats" ? "boosts" : "monetization") ? ViewController() : nil
    }
}

enum AppActions {
    enum Action { case statisticsMakeStarMonetizationController }

    static func perform(_ action: Action, _ context: any AccountContextProtocol, _ id: PeerId) -> ViewController?? {
        context.available.contains("stars") ? .some(ViewController()) : nil
    }
}
