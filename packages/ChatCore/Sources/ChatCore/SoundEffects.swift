import Foundation
import PlatformServices

public enum SoundEffect {
    case confetti
    case sent
    public var name: String {
        switch self {
        case .confetti:
            return "confetti"
        case .sent:
            return "sent"
        }
    }
    public var ext: String {
        switch self {
        case .confetti, .sent:
            return "mp3"
        }
    }
}

public func playSoundEffect(_ sound: SoundEffect) {
    guard let url = Bundle.main.url(forResource: sound.name, withExtension: sound.ext) else { return }
    Platform.current.sounds.playInterfaceEffect(contentsOf: url)
}

public func playSoundEffectBeep() {
    Platform.current.sounds.playInterfaceBeep()
}
