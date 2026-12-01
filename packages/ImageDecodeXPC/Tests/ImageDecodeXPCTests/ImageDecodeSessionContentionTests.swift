import XCTest
import ImageIO
import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeSessionContentionTests: XCTestCase {
    private final class Clock {
        private let lock = NSLock()
        private var value: TimeInterval = 0

        func now() -> TimeInterval {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func advance() {
            lock.lock()
            value += 6
            lock.unlock()
        }
    }

    private func gif(red: CGFloat = 1) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 1, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: red, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func options(probe: Bool = true) throws -> DecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 16, probeOnly: probe)
        options.gifSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    func testStalledSourceCreationDoesNotBlockOrBlameAnotherSession() throws {
        try checkStalledSourceCreation(sharedSession: false)
    }

    func testContendingSourceCreationReturnsBusyWithoutAttribution() throws {
        try checkStalledSourceCreation(sharedSession: true)
    }

    private func checkStalledSourceCreation(sharedSession: Bool) throws {
        let data = try gif()
        let healthyData = try gif(red: 0)
        XCTAssertNotEqual(data, healthyData)
        let options = try options()
        let clock = Clock()
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: clock.now, terminate: {})
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let stalledDone = DispatchSemaphore(value: 0)
        let healthyStarted = DispatchSemaphore(value: 0)
        let healthyDone = DispatchSemaphore(value: 0)
        let markers = UnsafeMutablePointer<UInt32>.allocate(capacity: 2)
        markers.initialize(repeating: 0, count: 2)
        defer { markers.deinitialize(count: 2); markers.deallocate() }
        let stalled = ImageDecodeEngine.SourceSession(makeSource: { data, options in
            if data != healthyData {
                entered.signal()
                _ = release.wait(timeout: .now() + 5)
            }
            return ImageDecodeEngine.Source(data: data, options: options)
        })
        let healthy = sharedSession ? stalled : ImageDecodeEngine.SourceSession()
        DispatchQueue.global().async {
            watchdog.guarded(marker: markers) {
                XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: stalled))
            }
            stalledDone.signal()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        DispatchQueue.global().async {
            watchdog.guarded(marker: markers.advanced(by: 1)) {
                healthyStarted.signal()
                let result = ImageDecodeEngine.decode(healthyData, options: options, session: healthy)
                if sharedSession {
                    XCTAssertEqual(result?.2["status"] as? String, "busy")
                } else {
                    XCTAssertEqual(result?.2["width"] as? Int, 16)
                }
            }
            healthyDone.signal()
        }
        XCTAssertEqual(healthyStarted.wait(timeout: .now() + 2), .success)
        let completed = healthyDone.wait(timeout: .now() + 1)
        XCTAssertEqual(completed, .success)
        clock.advance()
        watchdog.check()
        XCTAssertEqual(markers[0], 2)
        XCTAssertEqual(markers[1], 0)
        release.signal()
        XCTAssertEqual(stalledDone.wait(timeout: .now() + 2), .success)
        if completed != .success { XCTAssertEqual(healthyDone.wait(timeout: .now() + 2), .success) }
    }

    func testContendingFrameDecodeReturnsBusyWithoutAttribution() throws {
        let data = try gif()
        let options = try options(probe: false)
        var made: ImageDecodeEngine.Source?
        let session = ImageDecodeEngine.SourceSession(makeSource: { data, options in
            let source = ImageDecodeEngine.Source(data: data, options: options)
            made = source
            return source
        })
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: session))
        let source = try XCTUnwrap(made)
        let clock = Clock()
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: clock.now, terminate: {})
        let started = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        source.lock.lock()
        DispatchQueue.global().async {
            watchdog.guarded(marker: marker) {
                started.signal()
                let result = ImageDecodeEngine.decode(data, options: options, session: session)
                XCTAssertEqual(result?.2["status"] as? String, "busy")
            }
            done.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        let completed = done.wait(timeout: .now() + 1)
        XCTAssertEqual(completed, .success)
        clock.advance()
        watchdog.check()
        XCTAssertEqual(marker.pointee, 0)
        source.lock.unlock()
        if completed != .success { XCTAssertEqual(done.wait(timeout: .now() + 2), .success) }
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: session))
        XCTAssertEqual(session.creationCount, 1)
    }
}
