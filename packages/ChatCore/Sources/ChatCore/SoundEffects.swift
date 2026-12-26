import Foundation
import PlatformServices

public enum SoundEffect: String {
    case confetti, sent
    public var name: String { rawValue }
    public var ext: String { "mp3" }
}

public func playSoundEffect(_ sound: SoundEffect) {
    guard let url = Bundle.main.url(forResource: sound.name, withExtension: sound.ext) else { return }
    Platform.current.sounds.playInterfaceEffect(contentsOf: url)
}

public func playSoundEffectBeep() {
    Platform.current.sounds.playInterfaceBeep()
}
