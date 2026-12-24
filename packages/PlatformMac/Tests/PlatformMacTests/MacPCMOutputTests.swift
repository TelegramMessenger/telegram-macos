import Foundation
import PlatformMac
import PlatformServices
import XCTest

final class MacPCMOutputTests: XCTestCase {
    private final class CountingSource: PlatformPCMSource {
        private let lock = NSLock()
        private var rendered = 0
        private var calledOnMain = false

        var renderCount: Int { lock.lock(); defer { lock.unlock() }; return rendered }
        var renderedOnMain: Bool { lock.lock(); defer { lock.unlock() }; return calledOnMain }

        func render(into bytes: inout [UInt8], count: Int) -> Int {
            let onMain = Thread.isMainThread
            lock.lock()
            rendered += 1
            calledOnMain = calledOnMain || onMain
            lock.unlock()
            for index in 0 ..< min(count, bytes.count) {
                bytes[index] = UInt8(truncatingIfNeeded: index)
            }
            return count
        }
    }

    private let format = PlatformPCMFormat(sampleRate: 44100, channels: 2)

    private func whileTheMainThreadWaits(_ body: @escaping () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue(label: "MacPCMOutputTests").async {
            body()
            done.signal()
        }
        return done.wait(timeout: .now() + 10) == .success
    }

    func testOutputCallsFinishWhileTheMainThreadWaits() {
        let source = CountingSource()
        var started = false
        let finished = whileTheMainThreadWaits {
            guard let output = MacAudio().makeOutput(self.format, speed: 1, gain: 1, source: source) else { return }
            started = output.start()
            if started {
                let deadline = Date().addingTimeInterval(2)
                while source.renderCount == 0, Date() < deadline {
                    usleep(10_000)
                }
            }
            output.setSpeed(2)
            output.setVolume(0.5)
            output.reset {}
            output.stop()
            _ = output.start()
            output.close()
            output.close()
        }
        XCTAssertTrue(finished)
        if started {
            XCTAssertGreaterThan(source.renderCount, 0)
        }
        XCTAssertFalse(source.renderedOnMain)
    }

    func testOfflineOutputRendersWhileTheMainThreadWaits() {
        let source = CountingSource()
        var samples: [Float] = []
        let finished = whileTheMainThreadWaits {
            guard let output = MacAudio(offline: true).makeOutput(self.format, speed: 1, gain: 1, source: source) as? MacPCMOutput,
                  output.start() else { return }
            samples = output.render(frames: 512)
            output.close()
        }
        XCTAssertTrue(finished)
        XCTAssertEqual(samples.count, 1024)
        XCTAssertGreaterThan(source.renderCount, 0)
        XCTAssertFalse(source.renderedOnMain)
    }

    func testOutputRefusesFormatsItCannotPlay() {
        let source = CountingSource()
        XCTAssertNil(MacAudio(offline: true).makeOutput(PlatformPCMFormat(sampleRate: 0, channels: 2), speed: 1, gain: 1, source: source))
        XCTAssertNil(MacAudio(offline: true).makeOutput(PlatformPCMFormat(sampleRate: 44100, channels: 3), speed: 1, gain: 1, source: source))
    }

    func testOfflineRenderRefusesSlicesOverTheLimit() {
        let source = CountingSource()
        guard let output = MacAudio(offline: true).makeOutput(format, speed: 1, gain: 1, source: source) as? MacPCMOutput else {
            return XCTFail("no offline output")
        }
        XCTAssertTrue(output.render(frames: 4097).isEmpty)
        XCTAssertTrue(output.render(frames: 0).isEmpty)
        output.close()
    }
}
