import XCTest
import ImageIO
import ImageDecodeXPC
import libwebp
@testable import ImageDecodeServer

final class ImageDecodeServiceSchedulingTests: XCTestCase {
    func testAdmissionRedistributesSlotsWhenAnotherConnectionWaits() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 4, maximumBytes: 128)
        let first = UUID(), second = UUID()
        let tickets = (0 ..< 4).map { _ in admission.reserve(owner: first, bytes: 1)! }
        XCTAssertNil(admission.reserve(owner: second, bytes: 1))
        tickets[0].release()
        XCTAssertNil(admission.reserve(owner: first, bytes: 1))
        let secondTicket = admission.reserve(owner: second, bytes: 1)
        XCTAssertNotNil(secondTicket)
        withExtendedLifetime(secondTicket) {}
        tickets.forEach { $0.release() }
    }

    func testLargeSingleInputWaitsForMemoryWhileSmallInputsProceed() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128)
        let first = UUID(), second = UUID()
        let tickets = (0 ..< 8).map { _ in admission.reserve(owner: first, bytes: 10)! }
        XCTAssertNil(admission.reserve(owner: second, bytes: 80))
        for ticket in tickets.prefix(4) { ticket.release() }
        let small = admission.reserve(owner: first, bytes: 10)
        XCTAssertNotNil(small)
        small?.release()
        let large = admission.reserve(owner: second, bytes: 80)
        XCTAssertNotNil(large)
        withExtendedLifetime(large) {}
        tickets.forEach { $0.release() }
    }

    func testSmallRequestFitsWhileItsOwnerAlreadyHoldsALargeInput() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128)
        let first = UUID(), second = UUID()
        let large = admission.reserve(owner: first, bytes: 80)
        XCTAssertNotNil(large)
        XCTAssertNil(admission.reserve(owner: second, bytes: 80))
        let small = admission.reserve(owner: first, bytes: 1)
        XCTAssertNotNil(small)
        small?.release()
        large?.release()
        XCTAssertNotNil(admission.reserve(owner: second, bytes: 80))
    }

    func testDeadWaiterDoesNotReserveMemoryForever() {
        var clock: TimeInterval = 0
        let admission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128, clock: { clock })
        let first = UUID(), second = UUID()
        let ticket = admission.reserve(owner: first, bytes: 80)!
        XCTAssertNil(admission.reserve(owner: second, bytes: 80))
        ticket.release()
        clock = 6
        XCTAssertNotNil(admission.reserve(owner: first, bytes: 80))
    }

    func testSmallRequestsCanPassALargeRequestWaitingOnTheSameConnection() {
        let admission = ImageDecodeServiceAdmission(maximumCount: 16, maximumBytes: 128)
        let first = UUID(), second = UUID()
        let firstTicket = admission.reserve(owner: first, bytes: 60)!
        let secondTicket = admission.reserve(owner: second, bytes: 10)!
        XCTAssertNil(admission.reserve(owner: second, bytes: 80))
        let small = admission.reserve(owner: second, bytes: 1)
        XCTAssertNotNil(small)
        small?.release()
        firstTicket.release()
        secondTicket.release()
        XCTAssertNotNil(admission.reserve(owner: second, bytes: 80))
    }

    func testWatchdogBudgetRestartsForEachFrame() {
        var clock: TimeInterval = 0
        var terminations = 0
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: { clock }, terminate: { terminations += 1 })
        for _ in 0 ..< 100 {
            watchdog.guarded(marker: nil) {
                clock += 4
                watchdog.check()
            }
        }
        XCTAssertEqual(clock, 400)
        XCTAssertEqual(terminations, 0)
    }

    private func gif(frameCount: Int) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frameCount, nil)!
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
        for index in 0 ..< frameCount {
            context.setFillColor(CGColor(red: CGFloat(index % 10) / 10, green: CGFloat(index % 7) / 7, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.02]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testDefaultMaximumReservesActualDecodedOutputBytes() throws {
        let data = gif(frameCount: 1)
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

    private func sessionOptions(_ options: ImageDecodeOptions) throws -> DecodeOptions {
        var options = options
        options.gifSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    func testGIFSessionKeepsOneSourceThroughProbeAndSequentialFrames() throws {
        let data = gif(frameCount: 200)
        let session = ImageDecodeEngine.SourceSession()
        let probe = try sessionOptions(ImageDecodeOptions(probeOnly: true))
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: probe, session: session))
        let reference = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0 ..< 200 {
            let options = try sessionOptions(ImageDecodeOptions(maxPixelSize: 64, frameIndex: index, thumbnail: false, transform: false))
            let decoded = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            let result = try XCTUnwrap(ImageDecodeResult(surface: decoded.0, pixels: decoded.1, metadata: decoded.2))
            let image = try XCTUnwrap(result.image)
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(result.frameCount, 200)
            if index == 0 || index == 99 || index == 199 {
                let expectedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(reference, index, nil))
                let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
                context.draw(expectedImage, in: CGRect(x: 0, y: 0, width: 64, height: 64))
                let expected = try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
                let actual = try XCTUnwrap(image.dataProvider?.data as Data?)
                for row in 0 ..< 64 { XCTAssertEqual(actual.subdata(in: row * image.bytesPerRow ..< row * image.bytesPerRow + 256), expected.subdata(in: row * 256 ..< (row + 1) * 256)) }
            }
        }
        print("GIF_SESSION_200_FRAMES_MS=\((ProcessInfo.processInfo.systemUptime - start) * 1000)")
        XCTAssertEqual(session.creationCount, 1)
    }

    func testGIFSessionScaling() throws {
        for count in [100, 400] {
            let data = gif(frameCount: count)
            let options = try (0 ..< count).map { try sessionOptions(ImageDecodeOptions(maxPixelSize: 64, frameIndex: $0, thumbnail: false, transform: false)) }
            let session = ImageDecodeEngine.SourceSession()
            let start = ProcessInfo.processInfo.systemUptime
            for option in options { XCTAssertNotNil(autoreleasepool { ImageDecodeEngine.decode(data, options: option, session: session) }) }
            let sessionTime = ProcessInfo.processInfo.systemUptime - start
            let legacyStart = ProcessInfo.processInfo.systemUptime
            for option in options { XCTAssertNotNil(autoreleasepool { ImageDecodeEngine.decode(data, options: option) }) }
            let legacyTime = ProcessInfo.processInfo.systemUptime - legacyStart
            print("GIF_SCALING frames=\(count) session_ms=\(sessionTime * 1000) fresh_source_ms=\(legacyTime * 1000) sources=\(session.creationCount)")
            XCTAssertEqual(session.creationCount, 1)
        }
    }

    func testGIFSessionCapacityReturnsBusyUntilAnotherSessionCloses() throws {
        let data = gif(frameCount: 2)
        let options = try sessionOptions(ImageDecodeOptions(probeOnly: true))
        var sessions = (0 ..< 4).map { _ in ImageDecodeEngine.SourceSession() }
        for session in sessions {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        }
        let waiting = ImageDecodeEngine.SourceSession()
        let busy = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: waiting))
        XCTAssertEqual(busy.2["status"] as? String, "busy")
        sessions.removeLast()
        let admitted = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: waiting))
        XCTAssertNotNil(ImageDecodeResult(surface: admitted.0, pixels: admitted.1, metadata: admitted.2))
        withExtendedLifetime(sessions) {}
    }
    func testConcurrentDecodesOfOneCachedWebPSourceDoNotReturnBusy() throws {
        let data = try webP(canvas: 1024, frames: 4)
        let options = try XCTUnwrap(DecodeOptions(ImageDecodeOptions(maxPixelSize: 1024, format: .webP).dictionary))
        XCTAssertNotNil(ImageDecodeEngine.decode(data, options: options))
        let lock = NSLock()
        var busy = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let output = ImageDecodeEngine.decode(data, options: options)
            if output?.2["status"] as? String == "busy" {
                lock.lock()
                busy += 1
                lock.unlock()
            }
        }
        XCTAssertEqual(busy, 0)
    }

    private func webP(canvas: Int, frames: Int) throws -> Data {
        func little(_ value: Int, bytes: Int) -> Data { Data((0 ..< bytes).map { UInt8((value >> ($0 * 8)) & 255) }) }
        func chunk(_ name: String, _ data: Data) -> Data {
            Data(name.utf8) + little(data.count, bytes: 4) + data + (data.count % 2 == 0 ? Data() : Data([0]))
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let frame = try XCTUnwrap(convertToWebP(try XCTUnwrap(context.makeImage()), 90))
        var body = Data("WEBP".utf8)
        body += chunk("VP8X", Data([2, 0, 0, 0]) + little(canvas - 1, bytes: 3) + little(canvas - 1, bytes: 3))
        body += chunk("ANIM", Data(repeating: 0, count: 6))
        for index in 0 ..< frames {
            let header = Data(repeating: 0, count: 6) + little(31, bytes: 3) + little(31, bytes: 3) + little(20 + index % 2, bytes: 3) + Data([2])
            body += chunk("ANMF", header + frame.dropFirst(12))
        }
        return Data("RIFF".utf8) + little(body.count, bytes: 4) + body
    }

    private func webPSessionOptions(index: Int = 0, probe: Bool = false) throws -> DecodeOptions {
        var options = ImageDecodeOptions(maxPixelSize: 32, frameIndex: index, probeOnly: probe, format: .webP)
        options.webPSession = true
        return try XCTUnwrap(DecodeOptions(options.dictionary))
    }

    func testLargeWebPSessionDecodesEachFrameOnceAndResetsOnlyOnWrap() throws {
        let data = try webP(canvas: 2048, frames: 100)
        let session = ImageDecodeEngine.SourceSession()
        let probe = try XCTUnwrap(ImageDecodeEngine.decode(data, options: webPSessionOptions(probe: true), session: session))
        XCTAssertEqual(probe.2["count"] as? Int, 100)
        XCTAssertEqual(session.decodedWebPFrameCount, 0)
        for index in 0 ..< 100 {
            try autoreleasepool {
                let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: webPSessionOptions(index: index), session: session))
                let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
                XCTAssertEqual(result.image?.width, 32)
                XCTAssertEqual(session.decodedWebPFrameCount, index + 1)
            }
        }
        XCTAssertEqual(session.creationCount, 1)
        XCTAssertNotNil(try ImageDecodeEngine.decode(data, options: webPSessionOptions(), session: session))
        XCTAssertEqual(session.decodedWebPFrameCount, 101)
        XCTAssertEqual(session.creationCount, 1)
    }

    func testWebPSessionsHaveBoundedCountAndReleaseOnClose() throws {
        let data = try webP(canvas: 32, frames: 2)
        let options = try webPSessionOptions(probe: true)
        var sessions = (0 ..< 16).map { _ in ImageDecodeEngine.SourceSession() }
        for session in sessions {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        }
        let waiting = ImageDecodeEngine.SourceSession()
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: waiting)?.2["status"] as? String, "busy")
        sessions.removeLast()
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: waiting))
        XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        withExtendedLifetime(sessions) {}
    }

    func testWebPSessionsRespectRetainedCanvasMemoryBudget() throws {
        let data = try webP(canvas: 2048, frames: 2)
        let options = try webPSessionOptions(probe: true)
        var sessions = (0 ..< 5).map { _ in ImageDecodeEngine.SourceSession() }
        for session in sessions {
            let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: session))
            XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        }
        let waiting = ImageDecodeEngine.SourceSession()
        XCTAssertEqual(ImageDecodeEngine.decode(data, options: options, session: waiting)?.2["status"] as? String, "busy")
        sessions.removeLast()
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options, session: waiting))
        XCTAssertNotNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        withExtendedLifetime(sessions) {}
    }

    func testWebPOverWorkingSetLimitDoesNotAllocateAnimationCanvas() throws {
        let data = try webP(canvas: 4096, frames: 2)
        let session = ImageDecodeEngine.SourceSession()
        XCTAssertNotNil(try ImageDecodeEngine.decode(data, options: webPSessionOptions(probe: true), session: session))
        XCTAssertNil(try ImageDecodeEngine.decode(data, options: webPSessionOptions(), session: session))
        XCTAssertEqual(session.decodedWebPFrameCount, 0)
    }

    func testWorkingSetDistinguishesPermanentLimitFromTransientContention() throws {
        XCTAssertEqual(ImageDecodeWorkingSet.rasterBytes(width: 32, height: 32, webP: false, bitsPerComponent: 32), 32768)
        XCTAssertEqual(ImageDecodeWorkingSet.rasterBytes(width: 32, height: 32, webP: true), 40960)
        let budget = ImageDecodeOutputBudget(maximumBytes: 100)
        var first: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget, maximumBytes: 80)
        try first?.reserve(60)
        XCTAssertThrowsError(try first?.reserve(21)) { error in
            guard case ImageDecodeWorkingSet.Failure.limit = error else { return XCTFail("Expected permanent limit") }
        }
        let second = ImageDecodeWorkingSet(budget: budget, maximumBytes: 80)
        XCTAssertThrowsError(try second.reserve(60)) { error in
            guard case ImageDecodeWorkingSet.Failure.busy = error else { return XCTFail("Expected temporary contention") }
        }
        first = nil
        XCTAssertNoThrow(try second.reserve(60))
        XCTAssertEqual(second.bytes, 60)
    }

    func testWorkingSetGrowthRollsBackOnContentionAndReleasesItsTotalOnce() throws {
        let budget = ImageDecodeOutputBudget(maximumBytes: 100)
        let output = try XCTUnwrap(budget.reserve(bytes: 20))
        var workingSet: ImageDecodeWorkingSet? = ImageDecodeWorkingSet(budget: budget, maximumBytes: 100)
        try workingSet?.reserve(50)
        try workingSet?.reserve(20)
        XCTAssertThrowsError(try workingSet?.reserve(15)) { error in
            guard case ImageDecodeWorkingSet.Failure.busy = error else { return XCTFail("Expected temporary contention") }
        }
        XCTAssertEqual(workingSet?.bytes, 70)
        workingSet = nil
        let admitted = try XCTUnwrap(budget.reserve(bytes: 80))
        XCTAssertNil(budget.reserve(bytes: 1))
        output.release()
        output.release()
        admitted.release()
        XCTAssertNotNil(budget.reserve(bytes: 100))
    }

    func testSVGWorkingSetIncludesCanvasAndExpandedParserStorage() throws {
        let body = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"4096\" height=\"4096\"><path d=\"M0 0h4096v4096z\"/>" + String(repeating: " ", count: 3 * 1024 * 1024) + "</svg>"
        var options = ImageDecodeOptions(format: .svgNano)
        options.size = CGSize(width: 4096, height: 4096)
        XCTAssertNil(ImageDecodeEngine.decode(Data(body.utf8), options: options))
    }

    func testSVGClassExpansionCannotExceedAdmittedWorkingSet() throws {
        let style = "stroke-dasharray:" + String(repeating: "1,", count: 16000) + "1;"
        let shapes = String(repeating: "<path class=\"a\" d=\"M0 0h32v32z\"/>", count: 500)
        let data = Data(("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><style>.a{" + style + "}</style>" + shapes + "</svg>").utf8)
        var options = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano)
        options.size = CGSize(width: 32, height: 32)
        XCTAssertNil(ImageDecodeEngine.decode(data, options: options))
        let valid = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><path d=\"M0 0h32v32z\"/></svg>".utf8)
        XCTAssertNotNil(ImageDecodeEngine.decode(valid, options: options))
    }

    func testSVGNativeAllocationLimitRejectsExcessiveGradientGeometry() {
        let stops = String(repeating: "<stop offset=\"0.5\" stop-color=\"red\"/>", count: 800)
        let source = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"32\"><defs><linearGradient id=\"g\">" + stops + "</linearGradient></defs><path fill=\"url(#g)\" d=\"M0 0h32v32z\"/></svg>"
        var options = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano)
        options.size = CGSize(width: 32, height: 32)
        XCTAssertNil(ImageDecodeEngine.decode(Data(source.utf8), options: options))
    }

}
