import PlatformServices
import XCTest

final class SoundEffectsTests: XCTestCase {
    private final class Sounds: PlatformSounds, PlatformSound {
        let acceptsSystemSounds: Bool
        var audible: [PlatformSoundOutput] = []
        func isAudible(_ output: PlatformSoundOutput) -> Bool { audible.contains(output) }
        var volume: Float = 1
        var log: [String] = []

        init(acceptsSystemSounds: Bool) { self.acceptsSystemSounds = acceptsSystemSounds }

        func beep() { log.append("beep") }
        func playSystemSound(contentsOf url: URL) -> Bool { log.append("system \(url.lastPathComponent)"); return acceptsSystemSounds }
        func sound(named name: String) -> PlatformSound? { nil }
        func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { log.append("player \(url.lastPathComponent)"); return self }
        func sound(data: Data) -> PlatformSound? { nil }
        func play() -> Bool { log.append("play \(volume)"); return true }
        func stop() -> Bool { true }
    }

    private let system = PlatformSoundOutput.system, output = PlatformSoundOutput.playback

    private func log(acceptsSystemSounds: Bool, audible: [PlatformSoundOutput]) -> [String] {
        let sounds = Sounds(acceptsSystemSounds: acceptsSystemSounds)
        sounds.audible = audible
        sounds.playInterfaceEffect(contentsOf: URL(fileURLWithPath: "/sent.mp3"))
        return sounds.log
    }

    func testEffectsPlayAsSystemSoundsWithoutOpeningThePlayer() {
        XCTAssertEqual(log(acceptsSystemSounds: true, audible: [system, output]), ["system sent.mp3"])
        XCTAssertEqual(log(acceptsSystemSounds: true, audible: [system]), ["system sent.mp3"])
    }

    func testARejectedSystemSoundFallsBackToThePlayerAtTheFileVolume() {
        XCTAssertEqual(log(acceptsSystemSounds: false, audible: [system, output]), ["system sent.mp3", "player sent.mp3", "play 1.0"])
        XCTAssertEqual(log(acceptsSystemSounds: false, audible: [system]), ["system sent.mp3"])
    }

    func testAMutedSoundEffectsDeviceStaysSilent() {
        XCTAssertEqual(log(acceptsSystemSounds: true, audible: [output]), [])
    }
}
