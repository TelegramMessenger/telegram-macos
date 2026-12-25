import Foundation
import ImageDecodeXPC
import IsolatedServiceChecks
import PlatformServices
import XCTest

final class AnimatedPictureProcessTests: XCTestCase {
    private static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])
    private static let gif = Data(base64Encoded: "R0lGODlhBgADAIIAAAAAAP8AAAD/AAAA/////wAAAAAAAAAAACH5BAUCAAAALAAAAAAGAAMAAAMMGBGBEREYEYERERiRACH5BAUDAAAALAEAAQACAAEAAAMCKJIAIfkECQAAAAAsAwAAAAMAAgAAAwU4M4MwCQAh+QQNAQAAACwAAAIABgABAAADBUhEhEQJACH5BAUFAAAALAUAAAABAAIAAAMCSJQAIfkEBQoAAAAsAAAAAAYAAwAAAwwIAIAAMAgAgAAACJAAOw==")!
    private static let gifFrames = ["RRRRRR/RRRRRR/RRRRRR", "RRRRRR/RGGRRR/RRRRRR", "RRRBBB/RGGBRB/RRRRRR", "RRR.../RGG.../WWWWWW", "RRR..W/RGG..W/RRRRRR", "RRR..W/RBG..W/RRRRRR"]
    private static let gifSeconds = [0.02, 0.03, 0.1, 0.1, 0.05, 0.1]
    private static let webP = Data(base64Encoded: "UklGRhQBAABXRUJQVlA4WAoAAAASAAAABQAAAgAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAAMAAAEAACgAAAJWUDhMDwAAAC8DQAAABxD9j/4HIqL/AQBBTk1GNgAAAAAAAAAAAAMAAAEAAAEAAAJWUDhMHQAAAC8DQAAQHyAQSNofeo35DwFB0XXLBXYRTuEb0f8QAEFOTUY0AAAAAAAAAAAABQAAAgAACgAAAlZQOEwcAAAALwWAABAXMP/zP//zH8ADMmmb3FU3nVMc0f9gHkFOTUY+AAAAAAAAAAAABQAAAgAARgAAAlZQOEwlAAAALwWAABAXEPMvICjyfzQBQdF1ywX8gpq2DZh0XOWPoogj+h8fqAA=")!
    private static let webPFrames = ["RRRR../RRRR../......", ".GG.../RHHR../......", "....../..BB../WWWWWW", "HHHHHH/....../B....B"]
    private static let webPSeconds = [0.04, 0.001, 0.01, 0.07]
    private static let letters: [[UInt8]: Character] = [[0, 0, 0, 0]: ".", [255, 0, 0, 255]: "R", [0, 255, 0, 255]: "G", [0, 0, 255, 255]: "B", [255, 255, 255, 255]: "W", [128, 0, 0, 128]: "H"]
    private let backend = CountingBackend(programs: AnimatedPictureProcessTests.programs)
    private var earlier: Set<HelperProcesses.ID> = []

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }

    override func setUp() { earlier = Set(HelperProcesses.running(IsolatedHelper.imageDecode.name)) }

    private lazy var client: ImageDecodeClient = {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }()

    private func ask(_ client: ImageDecodeClient, _ data: Data, _ frame: Int?, isWebP: Bool = false, inSession: Bool = true, side: Int = 4096, colors: ImageDecodeColorSpace? = nil) -> ImageDecodeOutcome {
        var options = ImageDecodeOptions(maxPixelSize: side, frameIndex: frame ?? 0, thumbnail: false, transform: false, probeOnly: frame == nil, format: isWebP ? .webP : .automatic)
        (options.gifSession, options.webPSession) = (inSession && !isWebP, inSession && isWebP)
        options.displayColorSpace = colors
        let done = expectation(description: "answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: 6) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

    private func askWhileBusy(_ client: ImageDecodeClient, _ data: Data, _ frame: Int?, isWebP: Bool = false) -> ImageDecodeOutcome {
        let limit = Date(timeIntervalSinceNow: 4)
        var outcome = ask(client, data, frame, isWebP: isWebP)
        while isBusy(outcome), Date() < limit {
            Thread.sleep(forTimeInterval: 0.01)
            outcome = ask(client, data, frame, isWebP: isWebP)
        }
        return outcome
    }

    private func isBusy(_ outcome: ImageDecodeOutcome) -> Bool { if case .busy = outcome { return true } else { return false } }
    private func isRefused(_ outcome: ImageDecodeOutcome) -> Bool { if case .terminalFailure = outcome { return true } else { return false } }

    private func rows(_ raster: PlatformImage?) throws -> String {
        let raster = try XCTUnwrap(raster), pixels = Array(try XCTUnwrap(raster.pixels).premultipliedRGBA)
        let letters = stride(from: 0, to: pixels.count, by: 4).map { Self.letters[Array(pixels[$0 ..< $0 + 4])] ?? "?" }
        return stride(from: 0, to: letters.count, by: raster.width).map { String(letters[$0 ..< $0 + raster.width]) }.joined(separator: "/")
    }

    private func check(_ client: ImageDecodeClient, isWebP: Bool, _ indexes: [Int], inSession: Bool = true, line: UInt = #line) throws {
        let (data, frames, seconds) = isWebP ? (Self.webP, Self.webPFrames, Self.webPSeconds) : (Self.gif, Self.gifFrames, Self.gifSeconds)
        for index in indexes {
            let result = try XCTUnwrap(ask(client, data, index, isWebP: isWebP, inSession: inSession).result, "frame \(index)", line: line)
            XCTAssertEqual(try rows(result.raster), frames[index], "frame \(index)", line: line)
            XCTAssertEqual(isWebP ? (result.properties["duration"] as? NSNumber)?.doubleValue : result.gifFrameDuration, seconds[index], "frame \(index)", line: line)
            XCTAssertEqual(result.typeIdentifier, isWebP ? "org.webmproject.webp" : "com.compuserve.gif", line: line)
            XCTAssertEqual(result.frameCount, frames.count, line: line)
            XCTAssertEqual(result.originalSize, CGSize(width: 6, height: 3), line: line)
        }
    }

    private func noise(side: Int, frames: Int) -> Data {
        let size = [UInt8(side & 255), UInt8(side >> 8), UInt8(side & 255), UInt8(side >> 8)]
        var film = Data("GIF89a".utf8) + size + [0x80, 0, 0, 200, 40, 10, 20, 90, 250], state: UInt64 = 7
        for _ in 0 ..< frames {
            var bits = 0, count = 0, bytes: [UInt8] = []
            func add(_ code: Int) {
                bits |= code << count
                count += 3
                while count >= 8 { bytes.append(UInt8(bits & 255)); bits >>= 8; count -= 8 }
            }
            for index in 0 ..< side * side {
                if index % 2 == 0 { add(4) }
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                add(Int(state >> 40 & 1))
            }
            add(5)
            bytes.append(UInt8(bits & 255))
            film += [0x21, 0xf9, 4, 4, 5, 0, 0, 0, 0x2c, 0, 0, 0, 0] + size + [0, 2]
            for start in stride(from: 0, to: bytes.count, by: 255) {
                let part = bytes[start ..< min(start + 255, bytes.count)]
                film += [UInt8(part.count)] + part
            }
            film.append(0)
        }
        return film + [0x3b]
    }

    private func film(side: Int, frames: Int, largestFrameBytes: Int) -> Data {
        func bytes(_ value: Int, _ count: Int) -> Data { Data((0 ..< count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        let starts = Self.webP.indices.filter { Self.webP[$0...].starts(with: Data("ANMF".utf8)) }
        let frame = Self.webP[starts[0] + 8 ..< starts[1]], large = Data("ANMF".utf8) + bytes(largestFrameBytes, 4) + frame + Data(count: largestFrameBytes - frame.count)
        var body = Self.webP[8 ..< starts[0]] + large
        body.replaceSubrange(body.startIndex + 16 ..< body.startIndex + 22, with: bytes(side - 1, 3) + bytes(side - 1, 3))
        for _ in 1 ..< frames { body += Self.webP[starts[0] ..< starts[1]] }
        return Data("RIFF".utf8) + bytes(body.count, 4) + body
    }

    func testEveryFrameHasItsPixelsAndDelayInOrderBackwardsAndWithoutASession() throws {
        for isWebP in [false, true] {
            let session = client.uncached(), count = isWebP ? 4 : 6
            let probe = try XCTUnwrap(ask(session, isWebP ? Self.webP : Self.gif, nil, isWebP: isWebP).result)
            XCTAssertNil(probe.raster)
            XCTAssertEqual(probe.frameCount, count)
            XCTAssertEqual(probe.originalSize, CGSize(width: 6, height: 3))
            try check(session, isWebP: isWebP, Array(0 ..< count) + [1, 0, count - 1, 2])
            try check(client, isWebP: isWebP, [2, 0], inSession: false)
            XCTAssertTrue(isRefused(ask(session, isWebP ? Self.webP : Self.gif, count, isWebP: isWebP)))
            XCTAssertTrue(isRefused(ask(client.uncached(), isWebP ? Self.gif : Self.webP, 0, isWebP: isWebP)))
        }
        let played = expectation(description: "played"), client = client
        var frames: [RemoteWebPImageFrame?] = []
        DispatchQueue.global().async {
            let decoder = RemoteWebPImageDecoder(data: Self.webP, client: client)
            frames = (0 ..< 4).map { decoder?.frame(at: $0, decodeForDisplay: true) }
            played.fulfill()
        }
        wait(for: [played], timeout: 30)
        XCTAssertEqual(try frames.map { try rows($0?.raster) }, Self.webPFrames)
        XCTAssertEqual(frames.map { $0?.duration }, Self.webPSeconds)
        XCTAssertEqual(ask(client, PictureSample.gif, 0, inSession: false).result?.raster?.width, 64)
        XCTAssertEqual(ask(client, PictureSample.animatedWebP, 1, isWebP: true).result?.raster?.width, 64)
        XCTAssertEqual(backend.launches, 1)
    }

    func testSessionsAreIndependentLimitedAndFreedWhenTheyEnd() throws {
        var sessions = (0 ..< 4).map { _ in client.uncached() }
        for index in 0 ..< 6 { for session in sessions.prefix(2) { try check(session, isWebP: false, [index]) } }
        for session in sessions { try check(session, isWebP: false, [3]) }
        let next = client.uncached()
        XCTAssertTrue(isBusy(ask(next, Self.gif, 0)))
        sessions.removeFirst()
        XCTAssertNotNil(askWhileBusy(next, Self.gif, 0).result)
        try check(next, isWebP: false, [0, 1])
        for session in sessions { try check(session, isWebP: false, [4]) }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAnEndedSessionGivesItsMemoryBack() throws {
        let film = noise(side: 512, frames: 110), next = client.uncached()
        var sessions = (0 ..< 2).map { _ in client.uncached() }
        for session in sessions { XCTAssertNotNil(ask(session, film, 109).result?.raster) }
        XCTAssertTrue(isBusy(ask(next, film, 109)))
        sessions.removeFirst()
        XCTAssertNotNil(askWhileBusy(next, film, 109).result?.raster)
        sessions.removeAll()
        for _ in 0 ..< 25 { XCTAssertNotNil(askWhileBusy(client.uncached(), film, 109).result?.raster) }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAFilmThatCanNeverFitIsRefusedAndNotBusyForEver() {
        for (side, largest, fits) in [(512, 1_000_000, true), (1024, 1_600_000, false)] {
            let film = film(side: side, frames: 50, largestFrameBytes: largest)
            for frame in [nil, 0] {
                let answer = ask(client.uncached(), film, frame, isWebP: true)
                XCTAssertEqual(answer.result?.frameCount, fits ? 50 : nil, "\(side)")
                XCTAssertEqual(isRefused(answer), !fits, "\(side)")
            }
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testFramesAreConvertedToDisplayP3() throws {
        for (film, isWebP) in [(Self.gif, false), (Self.webP, true)] {
            let session = client.uncached()
            for inSession in [true, false] {
                let plain = try XCTUnwrap(ask(session, film, 2, isWebP: isWebP, inSession: inSession).result?.raster?.pixels)
                let converted = try XCTUnwrap(ask(session, film, 2, isWebP: isWebP, inSession: inSession, colors: .displayP3).result?.raster?.pixels)
                XCTAssertEqual(converted.colorSpace, .displayP3)
                XCTAssertEqual(converted.premultipliedRGBA, plain.converted(to: .displayP3)?.premultipliedRGBA)
                XCTAssertNotEqual(converted.premultipliedRGBA, plain.premultipliedRGBA)
                XCTAssertEqual(ask(session, film, 2, isWebP: isWebP, inSession: inSession).result?.raster?.pixels?.premultipliedRGBA, plain.premultipliedRGBA)
            }
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAFilmTooLargeToConvertIsRefusedAndStaysOpenWithoutTheMemoryForOpening() {
        func canvas(_ side: Int) -> Data {
            var film = noise(side: 4, frames: 5)
            film.replaceSubrange(6 ..< 10, with: [UInt8(side & 255), UInt8(side >> 8), UInt8(side & 255), UInt8(side >> 8)])
            return film
        }
        let large = canvas(4000), other = canvas(2200), session = client.uncached()
        var next: ImageDecodeClient? = client.uncached()
        for inSession in [true, true, false] { XCTAssertTrue(isRefused(ask(session, large, 1, inSession: inSession, colors: .displayP3))) }
        XCTAssertEqual(ask(next!, other, 1).result?.raster?.width, 2200)
        XCTAssertTrue(isRefused(ask(session, large, 1, colors: .displayP3)))
        XCTAssertTrue(isBusy(ask(session, large, 1)))
        next = nil
        XCTAssertEqual(askWhileBusy(session, large, 1).result?.raster?.width, 4000)
        XCTAssertEqual(ask(session, large, 1, side: 1024, colors: .displayP3).result?.raster?.width, 1024)
        XCTAssertEqual(backend.launches, 1)
    }

    func testOnlyOpeningAFilmNeedsTheMemoryForOpening() {
        let costly = film(side: 512, frames: 2, largestFrameBytes: 1_300_000), long = film(side: 1024, frames: 60, largestFrameBytes: 1000)
        let first = client.uncached(), second = client.uncached()
        for frame in 0 ..< 2 {
            XCTAssertNotNil(ask(first, costly, frame, isWebP: true).result)
            XCTAssertNotNil(ask(second, long, frame, isWebP: true).result)
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testOpenGIFsGiveTheMemoryForOpeningBack() {
        let film = noise(side: 512, frames: 40), sessions = (0 ..< 4).map { _ in client.uncached() }
        for frame in [0, 39] { for session in sessions { XCTAssertNotNil(ask(session, film, frame).result?.raster) } }
        XCTAssertEqual(backend.launches, 1)
    }

    func testFilmsWaitingForMemoryDontBlockEachOther() throws {
        let film = film(side: 1024, frames: 40, largestFrameBytes: 1_000_000)
        var sessions = (0 ..< 2).map { _ in client.uncached() }
        XCTAssertEqual(ask(sessions[0], film, nil, isWebP: true).result?.frameCount, 40)
        for _ in 0 ..< 2 {
            XCTAssertTrue(isBusy(ask(sessions[1], film, nil, isWebP: true)))
            XCTAssertNotNil(ask(sessions[0], film, 0, isWebP: true).result)
        }
        sessions.removeFirst()
        for frame in [nil, 39] { XCTAssertEqual(askWhileBusy(sessions[0], film, frame, isWebP: true).result?.frameCount, 40) }
        XCTAssertEqual(backend.launches, 1)
    }

    func testLongFilmsArePlayedAndFilmsOverTheLimitsAreRefused() throws {
        let long = client.uncached(), film = noise(side: 4, frames: 700)
        XCTAssertEqual(ask(long, film, nil).result?.frameCount, 700)
        for index in [0, 699, 3] { XCTAssertEqual(ask(long, film, index).result?.gifFrameDuration, 0.05) }
        XCTAssertTrue(isRefused(ask(client.uncached(), noise(side: 1, frames: 4097), nil)))
        let start = try XCTUnwrap(Self.webP.range(of: Data("ANMF".utf8))).lowerBound, end = Self.webP.count
        let frames = Data(repeatElement(Self.webP[start ..< end], count: 151).joined()), body = Self.webP[8 ..< start] + frames
        let large = Data("RIFF".utf8) + Data([0, 8, 16, 24].map { UInt8(truncatingIfNeeded: body.count >> $0) }) + body
        XCTAssertTrue(isRefused(ask(client.uncached(), large, nil, isWebP: true)))
        XCTAssertEqual(backend.launches, 1)
    }

    func testAWebPWithOneFrameIsShownLikeAnyOther() throws {
        let starts = Self.webP.indices.filter { Self.webP[$0...].starts(with: Data("ANMF".utf8)) }
        let body = Self.webP[8 ..< starts[1]], single = Data("RIFF".utf8) + Data([0, 8, 16, 24].map { UInt8(truncatingIfNeeded: body.count >> $0) }) + body
        let session = client.uncached(), result = try XCTUnwrap(ask(session, single, 0, isWebP: true).result)
        XCTAssertEqual(result.frameCount, 1)
        XCTAssertEqual(try rows(result.raster), Self.webPFrames[0])
        XCTAssertEqual((result.properties["duration"] as? NSNumber)?.doubleValue, 0.04)
        XCTAssertTrue(isRefused(ask(session, single, 1, isWebP: true)))
        let still = try XCTUnwrap(ask(client.uncached(), PictureSample.webP, 0, isWebP: true).result)
        XCTAssertEqual(still.frameCount, 1)
        XCTAssertEqual((still.properties["duration"] as? NSNumber)?.doubleValue, 0)
    }

    func testCutAndDamagedFilmsNeverBecomeAStillPicture() throws {
        let cut = Self.gif.dropLast(6)
        XCTAssertEqual(ask(client.uncached(), Data(cut), nil).result?.frameCount, 5)
        XCTAssertEqual(try rows(ask(client.uncached(), Data(cut), 4).result?.raster), Self.gifFrames[4])
        for (film, isWebP) in [(Self.gif, false), (Self.webP, true)] {
            for length in stride(from: 1, to: film.count, by: 3) {
                var damaged = film
                damaged[length] ^= 0xff
                for data in [Data(film.prefix(length)), damaged] {
                    let session = client.uncached(), probe = ask(session, data, nil, isWebP: isWebP).result
                    let frame = ask(session, data, 1, isWebP: isWebP).result
                    XCTAssertFalse(client.isPayloadPoisoned(data))
                    if let frame { XCTAssertEqual(frame.frameCount, probe?.frameCount) }
                    if isWebP, data.count < film.count { XCTAssertNil(probe) }
                }
            }
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testACancelledRequestAndAKilledHelperDontLoseTheFilm() throws {
        let session = client.uncached(), film = noise(side: 512, frames: 20)
        try check(session, isWebP: false, [5])
        let process = try XCTUnwrap(HelperProcesses.running(IsolatedHelper.imageDecode.name).first { !earlier.contains($0) })
        var options = ImageDecodeOptions(frameIndex: 19, thumbnail: false, transform: false)
        options.gifSession = true
        let cancelled = expectation(description: "cancelled"), sentBefore = ImageDecodeClient.sentCount
        XCTAssertTrue(HelperProcesses.stop(process))
        let task = session.decodeWithStatus(film, options: options, timeout: 6) {
            if case .unavailable = $0 { cancelled.fulfill() }
        }
        wait(for: [expectation(for: NSPredicate { _, _ in ImageDecodeClient.sentCount > sentBefore }, evaluatedWith: nil)], timeout: 30)
        task.cancel()
        XCTAssertTrue(HelperProcesses.resume(process))
        let again = expectation(description: "after the cancel")
        let retry = session.decodeWithRetry(film, options: options) {
            XCTAssertEqual($0?.raster?.width, 512)
            again.fulfill()
        }
        wait(for: [cancelled, again], timeout: 30)
        withExtendedLifetime(retry) {}
        try check(session, isWebP: false, [0, 1, 2])
        XCTAssertTrue(HelperProcesses.stop(process))
        let done = expectation(description: "after the restart"), sent = ImageDecodeClient.sentCount
        var raster: PlatformImage?
        let next = session.decodeWithRetry(film, options: options) {
            raster = $0?.raster
            done.fulfill()
        }
        wait(for: [expectation(for: NSPredicate { _, _ in ImageDecodeClient.sentCount > sent }, evaluatedWith: nil)], timeout: 30)
        XCTAssertTrue(HelperProcesses.end(process))
        wait(for: [done], timeout: 30)
        withExtendedLifetime(next) { XCTAssertEqual(raster?.width, 512) }
        try check(session, isWebP: false, [4, 5])
        XCTAssertFalse(client.isPayloadPoisoned(Self.gif))
        XCTAssertEqual(backend.launches, 2)
    }

    func testIdleWebPSessionsMakeRoom() throws {
        let sessions = (0 ..< 16).map { _ in client.uncached() }, next = client.uncached()
        for session in sessions { XCTAssertNotNil(ask(session, Self.webP, 0, isWebP: true).result) }
        Thread.sleep(forTimeInterval: 1.2)
        try check(next, isWebP: true, [0, 1, 2, 3])
        try check(sessions[0], isWebP: true, [3])
        XCTAssertEqual(backend.launches, 1)
    }
}
