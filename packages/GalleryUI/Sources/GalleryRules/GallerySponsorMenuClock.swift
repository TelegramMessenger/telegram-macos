import Foundation

struct GallerySponsorMenuClock {
    private(set) var adId = 0
    private(set) var deadline: Double?
    private(set) var pausedAt: Double?
    private var menuToken: UUID?

    var isOpen: Bool { menuToken != nil }

    mutating func replaceAd(deadline: Double?) {
        adId += 1
        self.deadline = deadline
        pausedAt = nil
    }

    func nextUpdateDelay(at now: Double, minDuration: Double) -> Double? {
        guard pausedAt == nil, let deadline, minDuration > 0 else { return nil }
        let remaining = deadline - now
        guard remaining > 0 else { return nil }
        let nextNumber = floor(min(remaining, minDuration * 0.99))
        return nextNumber == 0 ? remaining : remaining - nextNumber + 0.001
    }

    func isCurrentAd(_ id: Int) -> Bool {
        adId == id && deadline != nil
    }

    mutating func open(_ token: UUID, adId: Int, at now: Double) {
        guard isCurrentAd(adId), menuToken != token else { return }
        menuToken = token
        if let deadline, deadline > now, pausedAt == nil {
            pausedAt = now
        }
    }

    mutating func close(_ token: UUID, at now: Double) -> Bool {
        guard menuToken == token else { return false }
        menuToken = nil
        guard let pausedAt, let deadline else { return false }
        self.deadline = deadline + max(0, now - pausedAt)
        self.pausedAt = nil
        return true
    }
}
