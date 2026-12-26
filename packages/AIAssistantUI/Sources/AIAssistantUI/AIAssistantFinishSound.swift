import Foundation
import PlatformServices

enum AIAssistantFinishSound {
    private static let key = "ai_assistant_finish_sound"
    static let longAnswer: TimeInterval = 15
    private static var lastPlayed: Date?

    static var isEnabled: Bool {
        get {
            return UserDefaults.settings.object(forKey: key) as? Bool ?? true
        }
        set {
            UserDefaults.settings.set(newValue, forKey: key)
        }
    }

    static func play() {
        guard isEnabled else {
            return
        }
        let now = Date()
        if let lastPlayed, now.timeIntervalSince(lastPlayed) < 1.5 {
            return
        }
        lastPlayed = now
        guard let sound = Platform.current.sounds.sound(named: "Glass") else {
            return
        }
        sound.volume = 0.35
        sound.play()
    }
}
