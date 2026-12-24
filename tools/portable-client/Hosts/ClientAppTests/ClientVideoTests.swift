@testable import ClientApp
import Foundation
import IsolatedProcess
import MediaPlayback
import PlatformServices
import XCTest

final class ClientVideoTests: XCTestCase {
    private func open(_ info: [Int64], frame: [UInt8] = [], starts: ((Int64) -> [Int64])? = nil) -> PlaybackSession {
        func words(_ values: [Int64]) -> [UInt8] { values.flatMap { value in (0 ..< 8).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } } }
        let service = HeadlessIsolatedHelpers.service(.mediaPlayback) { request, _ in
            switch request.payload.first {
            case 1: return .success(Data(words([0] + info)))
            case 4:
                let from = request.payload.dropFirst(16).prefix(8).reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) }
                return .success(Data(words([0, starts == nil ? 1 : 0, 2] + (starts?(from) ?? [0, 40_000])) + frame + frame))
            default: return .success(Data(words([0])))
            }
        }
        let session = PlaybackSession(size: 1, edge: 16, rate: 30, service: service) { $1(nil) }
        let opened = expectation(description: "opened")
        session.open { _ in opened.fulfill() }
        wait(for: [opened], timeout: 5)
        return session
    }

    private func film(_ info: [Int64], frame: [UInt8]) -> ClientFilm {
        let film = ClientFilm(open(info, frame: frame), loops: false)
        let end = Date().addingTimeInterval(5)
        while !film.draw(Canvas(), CGRect(x: 0, y: 0, width: 8, height: 8), Radii(), at: 0), !film.hasFailed, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return film
    }

    #if os(Linux)
    func testTheHelperDecodesTheSampleVideoStickers() throws {
        let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)).isolatedService(.mediaPlayback)
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample").standardized
        for name in ["sticker.webm", "emoji.webm"] {
            let file = samples.appendingPathComponent(name)
            let session = PlaybackSession(size: Int64(try Data(contentsOf: file).count), edge: 160, rate: 30, service: service, source: PlaybackSession.file(file.path))
            let decoded = expectation(description: name)
            var frames: [PlaybackFrame] = []
            session.open { info in
                XCTAssertEqual(info?.hasPicture, true, name)
                session.frames(from: 0, count: 8) { batch in
                    frames = batch?.frames ?? []
                    decoded.fulfill()
                }
            }
            wait(for: [decoded], timeout: 20)
            XCTAssertEqual(frames.count, 8, name)
            for frame in frames { XCTAssertTrue(stride(from: 0, to: frame.pixels.count, by: 4).contains { frame.pixels[$0 + 3] > 0 && frame.pixels[$0 ..< $0 + 3].contains { $0 > 0 } }, name) }
        }
    }
    #endif

    func testALongWaitIsDrawnOnTheWay() {
        let waits = ClientApp.redrawing(.wait(1.1)).map { step -> Double in if case let .wait(seconds) = step { return seconds } else { return .infinity } }
        XCTAssertEqual(waits.count, 5)
        XCTAssertEqual(waits.reduce(0, +), 1.1, accuracy: 0.0001)
        XCTAssertEqual(ClientApp.redrawing(.hover(1, 2)).count, 1)
    }

    func testAVideoTravelsAsPlanesAndAStickerAsPixels() {
        let video = open([4, 2, 1_000_000, 0, 1 | 2 | 3 << 3]).info
        XCTAssertEqual(video?.look, PlatformVideoFrame.Look(matrix: .bt709, isFullRange: false, turn: .threeQuarters))
        XCTAssertEqual(video?.frameBytes, 12)
        let sticker = open([4, 2, 1_000_000, 0, 0]).info
        XCTAssertNil(sticker?.look)
        XCTAssertEqual(sticker?.frameBytes, 32)
    }

    func testAnUnknownDescriptionIsRefused() {
        for look in [2, 32, 33, -1] as [Int64] { XCTAssertNil(open([4, 2, 1_000_000, 0, look]).info, "\(look)") }
        XCTAssertNil(open([0, 0, 1_000_000, 1, 1]).info)
        XCTAssertNil(open([4, 2, 1_000_000, 0]).info)
        XCTAssertNotNil(open([0, 0, 1_000_000, 1, 0]).info)
    }

    func testBothKindsOfFramesAreDrawn() {
        XCTAssertFalse(film([4, 2, 1_000_000, 0, 1], frame: [UInt8](repeating: 128, count: 12)).hasFailed)
        XCTAssertFalse(film([4, 2, 1_000_000, 0, 0], frame: [UInt8](repeating: 255, count: 32)).hasFailed)
        XCTAssertTrue(film([4, 2, 1_000_000, 0, 1], frame: [UInt8](repeating: 128, count: 32)).hasFailed)
    }

    func testAVideoThatWasOutOfSightGoesOnAtThePresent() {
        let lock = NSLock(), place = CGRect(x: 0, y: 0, width: 8, height: 8)
        var asked: [Int64] = []
        let film = ClientFilm(open([4, 2, 600_000_000, 0, 0], frame: [UInt8](repeating: 255, count: 32)) { from in
            lock.withLock { asked.append(from) }
            return [from, from + 40_000]
        }, loops: false)
        for position in [0, 100_000_000] as [Int64] {
            let end = Date().addingTimeInterval(5)
            while lock.withLock({ asked.allSatisfy { $0 < position } }), Date() < end {
                _ = film.draw(Canvas(), place, Radii(), at: position)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        XCTAssertEqual(lock.withLock { asked.first { $0 > 1_000_000 } }, 100_000_000)
    }

    func testAFrameTurnsItsPicture() throws {
        let image = ClientImage()
        image.show(try XCTUnwrap(PlatformVideoFrame(width: 4, height: 2, look: .init(turn: .quarter), planes: [UInt8](repeating: 128, count: 12))))
        XCTAssertEqual(image.size, CGSize(width: 2, height: 4))
    }

    func testFramesFromAnotherThreadAreShownUntilTheSurfaceIsCleared() throws {
        let surface = ClientVideoSurface(), place = CGRect(x: 0, y: 0, width: 8, height: 8)
        XCTAssertFalse(surface.draw(Canvas(), place, Radii()))
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 4, height: 2, planes: [UInt8](repeating: 128, count: 12)))
        DispatchQueue.concurrentPerform(iterations: 200) { _ in surface.show(frame) }
        XCTAssertTrue(surface.draw(Canvas(), place, Radii()))
        XCTAssertTrue(surface.draw(Canvas(), place, Radii()))
        surface.clear()
        XCTAssertFalse(surface.draw(Canvas(), place, Radii()))
        surface.show(frame)
        XCTAssertTrue(surface.draw(Canvas(), place, Radii()))
    }
}
