import AppKit
import Postbox
import TelegramCore

public final class NewsRecommendationVisit {
    private static let activeVisits = NSMapTable<NSWindow, NewsRecommendationVisit>.weakToWeakObjects()

    private let recommendation: EngineFeedRecommendation
    private let uptime: () -> TimeInterval
    private var backgroundedAt: TimeInterval?
    private var observers: [NSObjectProtocol] = []
    private var ended = false

    public convenience init(recommendation: EngineFeedRecommendation) {
        self.init(recommendation: recommendation, uptime: { ProcessInfo.processInfo.systemUptime })
    }

    init(recommendation: EngineFeedRecommendation, uptime: @escaping () -> TimeInterval) {
        self.recommendation = recommendation
        self.uptime = uptime
        let center = NotificationCenter.default
        self.observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.didResignActive()
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.didBecomeActive()
            }
        ]
    }

    deinit {
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func didResignActive() {
        if self.backgroundedAt == nil {
            self.backgroundedAt = self.uptime()
        }
    }

    func didBecomeActive() {
        guard let since = self.backgroundedAt else { return }
        self.ended = self.ended || self.uptime() - since > 300
        self.backgroundedAt = nil
    }

    static func enterChannel(in window: NSWindow, visit: NewsRecommendationVisit?) {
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
        guard !self.ended, messageId.peerId == self.recommendation.messageId.peerId else { return nil }
        return EngineFeedAttribution(
            recommendation: self.recommendation,
            role: messageId == self.recommendation.messageId ? .opened : .neighbour
        )
    }
}
