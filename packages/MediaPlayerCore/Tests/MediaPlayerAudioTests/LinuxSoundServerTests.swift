#if canImport(PlatformLinux)
import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import MediaPlayerAudio

final class LinuxSoundServerTests: XCTestCase {
    private final class Server {
        private let lock = NSLock()
        private var isUp = false
        private var outputs: [UInt32: LinuxNativeSound.Wants] = [:]
        private var watches: [UInt32: LinuxNativeSound.Wants] = [:]
        var watchCount: Int { lock.withLock { watches.count } }

        func start() { lock.withLock { isUp = true } }

        func kill() {
            let lost = lock.withLock { () -> [UInt32: LinuxNativeSound.Wants] in
                defer { (isUp, outputs, watches) = (false, [:], [:]) }
                return outputs
            }
            lost.forEach { $1($0) }
        }

        func native() -> LinuxNativeSound {
            LinuxNativeSound(served: { self.lock.withLock { self.isUp } }, open: { id, _, _, wants in
                self.lock.withLock {
                    if self.isUp { self.outputs[id] = wants }
                    return self.isUp ? LinuxNativeSound.live : 2
                }
            }, need: { _ in 0 }, put: { _, _, count in count }, run: { _, _ in }, flush: { _ in }, gain: { _, _ in }, speed: { _, _ in },
            state: { id in self.lock.withLock { self.outputs[id] == nil ? 1 : LinuxNativeSound.live } }, played: { _ in 0 },
            close: { id in self.lock.withLock { self.outputs[id] = nil } }, watch: { id, changed in
                self.lock.withLock {
                    if self.isUp { self.watches[id] = changed }
                    return self.isUp ? LinuxNativeSound.live : 2
                }
            }, unwatch: { id in self.lock.withLock { self.watches[id] = nil } }, devices: { _ in 0 })
        }
    }

    private func waitUntil(_ line: UInt = #line, _ isDone: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 30)
        while !isDone(), Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertTrue(isDone(), line: line)
    }

    private func isRunning(_ renderer: MediaPlayerAudioRenderer) -> Bool {
        let answered = DispatchSemaphore(value: 0)
        var value = false
        renderer.isOutputRunning {
            value = $0
            answered.signal()
        }
        XCTAssertEqual(answered.wait(timeout: .now() + 4), .success)
        return value
    }

    func testPlaybackGoesOnWhenAServerThatCameAfterTheRendererIsKilled() throws {
        let server = Server()
        let previous = Platform.current
        Platform.install(Platform.headless(audio: LinuxAudio(native: server.native())))
        defer { Platform.install(previous) }
        AudioListener.retainOutputListener()
        defer { AudioListener.releaseOutputListener() }
        let renderer = MediaPlayerAudioRenderer(playAndRecord: false, forceAudioToSpeaker: false, baseRate: 1, volume: 1, updatedRate: {}, audioPaused: {})
        defer { renderer.stop() }
        renderer.flushBuffers(at: 0) {}
        renderer.start()
        renderer.setRate(0)
        var next = 0
        renderer.beginRequestingFrames(queue: DispatchQueue(label: "frames")) {
            guard next < 600 else { return .finished }
            defer { next += 1 }
            return .frame(PCMAudioChunk(samples: Data(count: 17640), sampleIndex: Int64(next * 4410), startSeconds: Double(next) / 10, endSeconds: Double(next + 1) / 10))
        }
        XCTAssertFalse(isRunning(renderer))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(server.watchCount, 0)
        for _ in 0 ..< 2 {
            server.start()
            renderer.setRate(1)
            waitUntil { isRunning(renderer) }
            waitUntil { server.watchCount == 1 }
            let before = renderer.clock.seconds
            server.kill()
            waitUntil { renderer.clock.seconds > before + 0.3 }
            XCTAssertFalse(isRunning(renderer))
        }
    }
}
#endif
