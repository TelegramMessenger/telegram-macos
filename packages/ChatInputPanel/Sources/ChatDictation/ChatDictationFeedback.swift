import Foundation
import InAppSettings
import PlatformServices

package enum ChatDictationFeedback {
    private static let startSound: PlatformSound? = {
        let sampleRate = 24000
        let count = sampleRate * 14 / 100
        var samples = Data()
        for index in 0 ..< count {
            let time = Double(index) / Double(sampleRate)
            let progress = Double(index) / Double(count)
            let envelope = pow(sin(.pi * progress), 2)
            let frequency = 660.0
            let first = sin(2 * .pi * frequency * time)
            let second = sin(2 * .pi * frequency * 1.5 * time)
            let sample = UInt16(bitPattern: Int16((first * (1 - progress) + second * progress) * envelope * 9000))
            samples.append(contentsOf: [UInt8(sample & 0xff), UInt8(sample >> 8)])
        }
        var wave = Data()
        func append(_ value: UInt32) {
            wave.append(contentsOf: [UInt8(value & 0xff), UInt8((value >> 8) & 0xff), UInt8((value >> 16) & 0xff), UInt8(value >> 24)])
        }
        wave.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + samples.count))
        wave.append(contentsOf: "WAVEfmt ".utf8)
        append(16)
        wave.append(contentsOf: [1, 0, 1, 0])
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        wave.append(contentsOf: [2, 0, 16, 0])
        wave.append(contentsOf: "data".utf8)
        append(UInt32(samples.count))
        wave.append(samples)
        let sound = Platform.current.sounds.sound(data: wave)
        sound?.volume = 0.25
        return sound
    }()

    package static func started() {
        Platform.current.haptics.perform(.levelChange, performanceTime: .now)
        if DeviceSettings.inAppSounds {
            startSound?.stop()
            startSound?.play()
        }
    }

    package static func finished() { Platform.current.haptics.perform(.alignment, performanceTime: .now) }
}
