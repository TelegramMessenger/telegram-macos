import Foundation

public struct AIAssistantCallLanguage {
    public static let lockVotes = 3
    public static let switchVotes = 2
    public static let probeEvery = 5
    public static let minimumText = 20

    public private(set) var current: String?
    private var votes: [String: Int] = [:]
    private var challenger: (language: String, count: Int)?
    private var chunks = 0

    public init(initial: String?) {
        self.current = initial
    }

    public mutating func set(_ language: String) {
        current = language
        votes = [:]
        challenger = nil
        chunks = 0
    }

    public mutating func shouldProbe() -> Bool {
        chunks += 1
        return current == nil || chunks % AIAssistantCallLanguage.probeEvery == 0
    }

    public mutating func observe(_ language: String?, textLength: Int) -> Bool {
        guard let language, textLength >= AIAssistantCallLanguage.minimumText else {
            return current == nil || language == current
        }
        guard let current else {
            votes[language, default: 0] += 1
            if votes[language, default: 0] >= AIAssistantCallLanguage.lockVotes {
                self.current = language
                votes = [:]
            }
            return true
        }
        if language == current {
            challenger = nil
            return true
        }
        let count = challenger?.language == language ? (challenger?.count ?? 0) + 1 : 1
        if count >= AIAssistantCallLanguage.switchVotes {
            self.current = language
            challenger = nil
            return true
        }
        challenger = (language, count)
        return false
    }
}
