import Foundation
import PlatformServices
import Postbox
import TelegramCore

public final class NewsRecommendationVisit {
    private static let activeVisits = NSMapTable<AnyObject, NewsRecommendationVisit>.weakToWeakObjects()

    private let recommendation: EngineFeedRecommendation?
    private let uptime: () -> TimeInterval
    private var backgroundedAt: TimeInterval?
    private var observers: [NSObjectProtocol] = []
    private var ended = false

    let translation: (from: String, to: String)?
    public convenience init?(attribution recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)?) {
        guard recommendation != nil || translation != nil else { return nil }
        self.init(recommendation: recommendation, translation: translation, uptime: { ProcessInfo.processInfo.systemUptime })
    }

    public convenience init(recommendation: EngineFeedRecommendation) { self.init(recommendation: recommendation, translation: nil) }

    init(recommendation: EngineFeedRecommendation?, translation: (from: String, to: String)? = nil, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.translation = translation
        self.recommendation = recommendation
        self.uptime = uptime
        let center = NotificationCenter.default
        self.observers = [
            center.addObserver(forName: Platform.current.application.notification(.didResignActive), object: nil, queue: .main) { [weak self] _ in
                self?.didResignActive()
            },
            center.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: .main) { [weak self] _ in
                self?.didBecomeActive()
            }
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func didResignActive() {
        self.backgroundedAt = self.backgroundedAt ?? self.uptime()
    }

    func didBecomeActive() {
        guard let since = self.backgroundedAt else { return }
        self.ended = self.ended || self.uptime() - since > 300
        self.backgroundedAt = nil
    }

    static func enterChannel(in window: PlatformWindow, visit: NewsRecommendationVisit?) {
        if let previous = self.activeVisits.object(forKey: window), previous !== visit {
            previous.ended = true
        }
        if let visit, !visit.ended {
            self.activeVisits.setObject(visit, forKey: window)
        } else {
            self.activeVisits.removeObject(forKey: window)
        }
    }

    func attribution(for messageId: MessageId) -> EngineFeedAttribution? {
        guard !self.ended, let recommendation, messageId.peerId == recommendation.messageId.peerId else { return nil }
        return EngineFeedAttribution(
            recommendation: recommendation,
            role: messageId == recommendation.messageId ? .opened : .neighbour
        )
    }
}
