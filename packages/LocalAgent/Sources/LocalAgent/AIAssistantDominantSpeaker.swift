import Foundation

public struct AIAssistantDominantSpeaker {
    public static let threshold: Double = 0.04
    public static let switchRatio: Double = 1.6
    public static let switchHold: Double = 0.3
    public static let silenceHold: Double = 0.8
    public static let smoothing: Double = 0.25

    private var levels: [String: Double] = [:]
    private var lastTime: Double?
    private var challenger: (name: String, since: Double)?
    private var quietSince: Double?
    public private(set) var current: String?

    public init() {}

    @discardableResult
    public mutating func update(_ input: [String: Double], at time: Double) -> String? {
        let dt = lastTime.map { max(0, min(1, time - $0)) } ?? 0.1
        lastTime = time
        let keep = exp(-dt / AIAssistantDominantSpeaker.smoothing)
        for name in Set(levels.keys).union(input.keys) {
            let value = (levels[name] ?? 0) * keep + (input[name] ?? 0) * (1 - keep)
            levels[name] = value < 0.001 ? nil : value
        }
        let loudest = levels.max { $0.value < $1.value }
        guard let loudest, loudest.value >= AIAssistantDominantSpeaker.threshold else {
            challenger = nil
            if current != nil {
                let since = quietSince ?? time
                quietSince = since
                if time - since >= AIAssistantDominantSpeaker.silenceHold {
                    current = nil
                    quietSince = nil
                }
            }
            return current
        }
        quietSince = nil
        guard let speaking = current else {
            current = loudest.key
            challenger = nil
            return current
        }
        let held = levels[speaking] ?? 0
        guard loudest.key != speaking, held < AIAssistantDominantSpeaker.threshold || loudest.value >= held * AIAssistantDominantSpeaker.switchRatio else {
            challenger = nil
            return current
        }
        if let challenger, challenger.name == loudest.key {
            if time - challenger.since >= AIAssistantDominantSpeaker.switchHold {
                current = loudest.key
                self.challenger = nil
            }
        } else {
            challenger = (loudest.key, time)
        }
        return current
    }

    private static let hallucinations: [String] = [
        "субтитры", "субтитров", "продолжение следует", "редактор субтитров", "корректор", "спасибо за просмотр", "подписывайтесь на канал", "dimatorzok",
        "thank you for watching", "thanks for watching", "please subscribe", "subtitles by", "amara.org", "you"
    ]

    public static func isHallucination(_ text: String) -> Bool {
        let lowered = text.lowercased()
        let letters = lowered.filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)
        guard !letters.isEmpty else {
            return true
        }
        if hallucinations.contains(letters) {
            return true
        }
        return letters.count < 80 && hallucinations.contains { $0.count > 6 && lowered.contains($0) }
    }
}
