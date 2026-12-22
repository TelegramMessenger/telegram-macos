import XCTest
import ImageIO
import ImageDecodeXPC
import ImageDecodeCore
@testable import ImageDecodeServer

final class ImageDecodeServiceSchedulingTests: XCTestCase {
    private func gif(frameCount: Int, side: Int = 64, red: CGFloat? = nil) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frameCount, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        for index in 0 ..< frameCount {
            let r = red ?? CGFloat(index % 10) / 10
            context.setFillColor(CGColor(red: r, green: red == nil ? CGFloat(index % 7) / 7 : 0, blue: red == nil ? 1 : 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.02]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func gifOptions(_ options: ImageDecodeOptions) throws -> DecodeOptions {
        var options = options; options.gifSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    private func webPOptions(index: Int = 0, probe: Bool = false) throws -> DecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 32, frameIndex: index, probeOnly: probe, format: .webP)
        options.webPSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    private func checkSessionCapacity(data: Data, options: DecodeOptions, limit: Int) throws {
        var sessions = (0 ..< limit).map { _ in ImageDecodeEngine.SourceSession() }
        for session in sessions {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        }
        let waiting = ImageDecodeEngine.SourceSession()
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: waiting)?.2["status"] as? String, "busy")
        sessions.removeLast()
        let admitted = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: waiting))
        XCTAssertNotNil(ImageDecodeResult(surface: admitted.0, pixels: admitted.1, metadata: admitted.2))
        withExtendedLifetime(sessions) {}
    }

    func testAdmissionRedistributionFairnessAndDeadWaiterExpiry() {
        let first = UUID(), second = UUID()
        let slots = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 128)
        let tickets = (0 ..< 4).map { _ in slots.reserve(owner: first, bytes: 1)! }
        XCTAssertNil(slots.reserve(owner: second, bytes: 1))
        tickets[0].release()
        XCTAssertNil(slots.reserve(owner: first, bytes: 1))
        let granted = slots.reserve(owner: second, bytes: 1)
        XCTAssertNotNil(granted)
        withExtendedLifetime(granted) {}
        tickets.forEach { $0.release() }

        let memory = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128)
        let memTickets = (0 ..< 8).map { _ in memory.reserve(owner: first, bytes: 10)! }
        XCTAssertNil(memory.reserve(owner: second, bytes: 80))
        for ticket in memTickets.prefix(4) { ticket.release() }
        let small = memory.reserve(owner: first, bytes: 10)
        XCTAssertNotNil(small); small?.release()
        let large = memory.reserve(owner: second, bytes: 80)
        XCTAssertNotNil(large); large?.release()
        memTickets.forEach { $0.release() }

        let heldLarge = memory.reserve(owner: first, bytes: 80)
        XCTAssertNotNil(heldLarge)
        XCTAssertNil(memory.reserve(owner: second, bytes: 80))
        let tiny = memory.reserve(owner: first, bytes: 1)
        XCTAssertNotNil(tiny); tiny?.release(); heldLarge?.release()
        let otherLarge = memory.reserve(owner: second, bytes: 80)
        XCTAssertNotNil(otherLarge); otherLarge?.release()

        let sameConnA = memory.reserve(owner: first, bytes: 60)!
        let sameConnB = memory.reserve(owner: second, bytes: 10)!
        XCTAssertNil(memory.reserve(owner: second, bytes: 80))
        let bypass = memory.reserve(owner: second, bytes: 1)
        XCTAssertNotNil(bypass); bypass?.release(); sameConnA.release(); sameConnB.release()
        XCTAssertNotNil(memory.reserve(owner: second, bytes: 80))

        var clock: TimeInterval = 0
        let expiring = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128, clock: { clock })
        let ticket = expiring.reserve(owner: first, bytes: 80)!
        XCTAssertNil(expiring.reserve(owner: second, bytes: 80))
        ticket.release()
        clock = 6
        XCTAssertNotNil(expiring.reserve(owner: first, bytes: 80))
    }

    func testWatchdogBudgetRestartsForEachFrame() {
        var clock: TimeInterval = 0, terminations = 0
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: { clock }, terminate: { terminations += 1 })
        for _ in 0 ..< 100 { watchdog.guarded(marker: nil) { clock += 4; watchdog.check() } }
        XCTAssertEqual(clock, 400)
        XCTAssertEqual(terminations, 0)
    }

    func testDefaultMaximumReservesActualDecodedOutputBytes() throws {
        let data = try gif(frameCount: 1)
        let options = try XCTUnwrap(DecodeOptions(ImageDecodeOptions().dictionary))
        var tickets: [ImageDecodeServiceAdmission.Ticket] = []
        var results: [ImageDecodeResult] = []
        for _ in 0 ..< 16 {
            let reply = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, retainOutput: { tickets.append($0) }))
            let result = try XCTUnwrap(ImageDecodeResult(surface: reply.0, pixels: reply.1, metadata: reply.2))
            XCTAssertEqual(result.image?.width, 64)
            XCTAssertEqual(result.image?.height, 64)
            results.append(result)
        }
        XCTAssertEqual(tickets.count, 16)
        withExtendedLifetime((tickets, results)) {}
    }

    func testGIFSessionKeepsOneSourceThroughProbeAndSequentialFrames() throws {
        let data = try gif(frameCount: 200)
        let session = ImageDecodeEngine.SourceSession()
        XCTAssertNotNil(try ImageDecodeEngine.decode(data, options: gifOptions(ImageDecodeOptions(probeOnly: true)), session: session))
        let reference = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        for index in 0 ..< 200 {
            let options = try gifOptions(ImageDecodeOptions(maxPixelSize: 64, frameIndex: index, thumbnail: false, transform: false))
            let decoded = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            let result = try XCTUnwrap(ImageDecodeResult(surface: decoded.0, pixels: decoded.1, metadata: decoded.2))
            let image = try XCTUnwrap(result.image)
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(result.frameCount, 200)
            if index == 0 || index == 99 || index == 199 {
                let expectedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(reference, index, nil))
                let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
                ctx.draw(expectedImage, in: CGRect(x: 0, y: 0, width: 64, height: 64))
                XCTAssertEqual(try pixelRows(image), try pixelRows(try XCTUnwrap(ctx.makeImage())))
            }
        }
        XCTAssertEqual(session.creationCount, 1)
    }

    func testSessionCapacityReturnsBusyUntilClosedForGIFAndWebP() throws {
        try checkSessionCapacity(data: try gif(frameCount: 2), options: try gifOptions(ImageDecodeOptions(probeOnly: true)), limit: 4)
        try checkSessionCapacity(data: try makeAnimatedWebP(canvas: 32, frames: 2), options: try webPOptions(probe: true), limit: 16)
        try checkSessionCapacity(data: try makeAnimatedWebP(canvas: 2048, frames: 2), options: try webPOptions(probe: true), limit: 5)
    }

    func testConcurrentDecodesOfOneCachedWebPSourceDoNotReturnBusy() throws {
        let data = try makeAnimatedWebP(canvas: 1024, frames: 4)
        let options = try XCTUnwrap(DecodeOptions(ImageDecodeOptions(maxPixelSize: 1024, format: .webP).dictionary))
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options))
        let busy = Locked(0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if ImageDecodeEngine.decode(data, options: options)?.2["status"] as? String == "busy" { busy.withLock { $0 += 1 } }
        }
        XCTAssertEqual(busy.current, 0)
    }

    func testLargeWebPSessionDecodesEachFrameOnceAndRejectsOverWorkingSetLimit() throws {
        let data = try makeAnimatedWebP(canvas: 2048, frames: 100)
        let session = ImageDecodeEngine.SourceSession()
        let probe = try XCTUnwrap(ImageDecodeEngine.decode(data, options: webPOptions(probe: true), session: session))
        XCTAssertEqual(probe.2["count"] as? Int, 100)
        XCTAssertEqual(session.decodedWebPFrameCount, 0)
        for index in 0 ..< 100 {
            try autoreleasepool {
                let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: webPOptions(index: index), session: session))
                XCTAssertEqual(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2)?.image?.width, 32)
                XCTAssertEqual(session.decodedWebPFrameCount, index + 1)
            }
        }
        XCTAssertEqual(session.creationCount, 1)
        XCTAssertNotNil(try ImageDecodeEngine.decode(data, options: webPOptions(), session: session))
        XCTAssertEqual(session.decodedWebPFrameCount, 101)
        XCTAssertEqual(session.creationCount, 1)

        let oversized = try makeAnimatedWebP(canvas: 4096, frames: 2)
        let limited = ImageDecodeEngine.SourceSession()
        XCTAssertNotNil(try ImageDecodeEngine.decode(oversized, options: webPOptions(probe: true), session: limited))
        XCTAssertNil(try ImageDecodeEngine.decode(oversized, options: webPOptions(), session: limited))
        XCTAssertEqual(limited.decodedWebPFrameCount, 0)
    }

    func testWorkingSetLimitsContentionRollbackAndRelease() throws {
        XCTAssertEqual(ImageDecodeWorkingSet.rasterBytes(width: 32, height: 32, webP: false, bitsPerComponent: 32), 32768)
        XCTAssertEqual(ImageDecodeWorkingSet.rasterBytes(width: 32, height: 32, webP: true), 40960)
        let budget = ImageDecodeOutputBudget(maximumBytes: 100)
        var first: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget, maximumBytes: 80)
        try first?.reserve(60)
        XCTAssertThrowsError(try first?.reserve(21)) { if case ImageDecodeWorkingSet.Failure.limit = $0 {} else { XCTFail("Expected limit") } }
        let second = ImageDecodeWorkingSet(budget: budget, maximumBytes: 80)
        XCTAssertThrowsError(try second.reserve(60)) { if case ImageDecodeWorkingSet.Failure.busy = $0 {} else { XCTFail("Expected busy") } }
        first = nil
        XCTAssertNoThrow(try second.reserve(60))
        XCTAssertEqual(second.bytes, 60)

        let budget2 = ImageDecodeOutputBudget(maximumBytes: 100)
        let output = try XCTUnwrap(budget2.reserve(bytes: 20))
        var workingSet: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget2, maximumBytes: 100)
        try workingSet?.reserve(50)
        try workingSet?.reserve(20)
        XCTAssertThrowsError(try workingSet?.reserve(15)) { if case ImageDecodeWorkingSet.Failure.busy = $0 {} else { XCTFail("Expected busy") } }
        XCTAssertEqual(workingSet?.bytes, 70)
        workingSet = nil
        let admitted = try XCTUnwrap(budget2.reserve(bytes: 80))
        XCTAssertNil(budget2.reserve(bytes: 1))
        output.release(); output.release(); admitted.release()
        XCTAssertNotNil(budget2.reserve(bytes: 100))
    }

    func testSVGWorkingSetClassExpansionAndGradientAllocationLimits() throws {
        var largeOpt = ImageDecodeOptions(format: .svgNano); largeOpt.size = CGSize(width: 4096, height: 4096)
        let body = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"4096\" height=\"4096\"><path d=\"M0 0h4096v4096z\"/>" + String(repeating: " ", count: 3 * 1024 * 1024) + "</svg>"
        XCTAssertNil(ImageDecodeEngine.decode(Data(body.utf8), options: largeOpt))

        var smallOpt = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano); smallOpt.size = CGSize(width: 32, height: 32)
        let style = "stroke-dasharray:" + String(repeating: "1,", count: 16000) + "1;"
        let shapes = String(repeating: "<path class=\"a\" d=\"M0 0h32v32z\"/>", count: 500)
        XCTAssertNil(ImageDecodeEngine.decode(Data(("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><style>.a{" + style + "}</style>" + shapes + "</svg>").utf8), options: smallOpt))
        XCTAssertNotNil(ImageDecodeEngine.decode(Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><path d=\"M0 0h32v32z\"/></svg>".utf8), options: smallOpt))

        let stops = String(repeating: "<stop offset=\"0.5\" stop-color=\"red\"/>", count: 800)
        let gradient = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><defs><linearGradient id=\"g\">" + stops + "</linearGradient></defs><path fill=\"url(#g)\" d=\"M0 0h32v32z\"/></svg>"
        XCTAssertNil(ImageDecodeEngine.decode(Data(gradient.utf8), options: smallOpt))
    }

    func testStalledSourceCreationAndContendingSessionAttribution() throws {
        for sharedSession in [false, true] {
            let data = try gif(frameCount: 1, side: 16, red: 1), healthyData = try gif(frameCount: 1, side: 16, red: 0)
            XCTAssertNotEqual(data, healthyData)
            let options = try gifOptions(ImageDecodeOptions(maxPixelSize: 16, probeOnly: true))
            let clock = Locked<TimeInterval>(0)
            let watchdog = ImageDecodeWatchdog(limit: 5, clock: { clock.current }, terminate: {})
            let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), stalledDone = DispatchSemaphore(value: 0), healthyStarted = DispatchSemaphore(value: 0), healthyDone = DispatchSemaphore(value: 0)
            let board = ImageDecodeLimits.makeBoard()!
            let markers = [0, 1].map { ImageDecodeLimits.marker(board, slot: Int32($0))! }
            let stalled = ImageDecodeEngine.SourceSession(makeSource: { input, opt in
                if input != healthyData { entered.signal(); _ = release.wait(timeout: .now() + 5) }
                return ImageDecodeEngine.Source(data: input, options: opt)
            })
            let healthy = sharedSession ? stalled : ImageDecodeEngine.SourceSession()
            DispatchQueue.global().async { watchdog.guarded(marker: markers[0]) { XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: stalled)) }; stalledDone.signal() }
            XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
            DispatchQueue.global().async {
                watchdog.guarded(marker: markers[1]) {
                    healthyStarted.signal()
                    let result = ImageDecodeEngine.decode(healthyData, options: options, session: healthy)
                    if sharedSession { XCTAssertEqual(result?.2["status"] as? String, "busy") } else { XCTAssertEqual(result?.2["width"] as? Int, 16) }
                }
                healthyDone.signal()
            }
            XCTAssertEqual(healthyStarted.wait(timeout: .now() + 2), .success)
            let completed = healthyDone.wait(timeout: .now() + 1)
            XCTAssertEqual(completed, .success)
            clock.withLock { $0 += 6 }; watchdog.check()
            XCTAssertEqual(markers[0].value, 2); XCTAssertEqual(markers[1].value, 0)
            release.signal()
            XCTAssertEqual(stalledDone.wait(timeout: .now() + 2), .success)
            if completed != .success { XCTAssertEqual(healthyDone.wait(timeout: .now() + 2), .success) }
        }
    }

    func testContendingFrameDecodeReturnsBusyWithoutAttribution() throws {
        let data = try gif(frameCount: 1, side: 16, red: 1)
        let options = try gifOptions(ImageDecodeOptions(maxPixelSize: 16, probeOnly: false))
        var made: ImageDecodeEngine.Source?
        let session = ImageDecodeEngine.SourceSession(makeSource: { let s = ImageDecodeEngine.Source(data: $0, options: $1); made = s; return s })
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: session))
        let source = try XCTUnwrap(made)
        let clock = Locked<TimeInterval>(0)
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: { clock.current }, terminate: {})
        let started = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let marker = ImageDecodeLimits.marker(ImageDecodeLimits.makeBoard()!, slot: 0)!
        source.lock.lock()
        DispatchQueue.global().async {
            watchdog.guarded(marker: marker) { started.signal(); XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: session)?.2["status"] as? String, "busy") }
            done.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        let completed = done.wait(timeout: .now() + 1)
        XCTAssertEqual(completed, .success)
        clock.withLock { $0 += 6 }; watchdog.check()
        XCTAssertEqual(marker.value, 0)
        source.lock.unlock()
        if completed != .success { XCTAssertEqual(done.wait(timeout: .now() + 2), .success) }
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options, session: session))
        XCTAssertEqual(session.creationCount, 1)
    }
}
