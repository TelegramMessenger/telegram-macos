#if !os(macOS)
import Foundation
import MediaDecodeSession
import XCTest

final class MediaDecodeLargeFilmTests: XCTestCase {
    private struct Picture: Equatable {
        let pts: Int64
        let planes: [Data]
    }

    private static let processors = Int64(ProcessInfo.processInfo.activeProcessorCount)
    private static var room = Int64.max
    private static var reserved: Int64 = 0

    private func play(_ name: String, room: Int64 = .max, hardware: Bool = false, after count: Int = 0, from milliseconds: Int64? = nil) throws -> (pictures: [Picture], status: Int, reserved: Int64) {
        Self.room = room
        Self.reserved = 0
        var options = MDSessionOptions(), frame = MDSessionFrame()
        (options.video, options.hardware) = (true, hardware)
        options.reserveWorking = { _, bytes in
            guard bytes <= MediaDecodeLargeFilmTests.room else { return false }
            MediaDecodeLargeFilmTests.reserved = bytes
            return true
        }
        return try MediaDecodeSessionTests.withSession(MediaDecodeHelperTestCase.film(name), options) { session in
            let session = try XCTUnwrap(session)
            for _ in 0 ..< count { XCTAssertEqual(Int(MDSessionRead(session, &frame)), Int(MDDecodeFrame)) }
            if let milliseconds { XCTAssertTrue(MDSessionSeek(session, milliseconds, 1000)) }
            var pictures: [Picture] = [], status = Int(MDSessionRead(session, &frame))
            while status == Int(MDDecodeFrame) {
                let width = Int(frame.width), height = Int(frame.height), sample = frame.layout.tenBit ? 2 : 1
                let planes = (0 ..< Int(frame.layout.planeCount)).map { plane -> Data in
                    let row = (plane == 1 ? (width + 1) / 2 * 2 : width) * sample, rows = plane == 1 ? (height + 1) / 2 : height
                    var bytes = [UInt8](repeating: 0, count: row * rows)
                    XCTAssertTrue(MDSessionCopyPlane(session, Int32(plane), &bytes, row, bytes.count))
                    return Data(bytes)
                }
                pictures.append(Picture(pts: frame.pts, planes: planes))
                status = Int(MDSessionRead(session, &frame))
            }
            return (pictures, status, Self.reserved)
        }
    }

    func testALargeFilmHasTheSamePicturesOnOneThreadAndOnSeveral() throws {
        let pixels: Int64 = 1920 * 1088, alone = pixels * 32 + 2 << 20
        for (start, count) in [(nil, 20), (400, 8)] as [(Int64?, Int)] {
            let several = try play("large.mp4", from: start), one = try play("large.mp4", room: alone, from: start)
            XCTAssertEqual([several.status, one.status], [Int(MDDecodeEnd), Int(MDDecodeEnd)])
            XCTAssertEqual(several.pictures.count, count)
            XCTAssertTrue(several.pictures == one.pictures)
            XCTAssertEqual(one.reserved, alone)
            XCTAssertEqual(several.reserved, alone + (min(Self.processors, 4) - 1) * pixels * 4)
        }
    }

    func testA4KFilmWithTenBitsFitsIntoTheMemoryOfTheHelper() throws {
        let pixels: Int64 = 3840 * 2176, alone: Int64 = 3904 * 2240 * 28 + 2 << 20
        let several = try play("ten-bits-4k.mp4"), one = try play("ten-bits-4k.mp4", room: pixels * 32 + 2 << 20)
        XCTAssertEqual([several.status, one.status], [Int(MDDecodeEnd), Int(MDDecodeEnd)])
        XCTAssertEqual(several.pictures.count, 6)
        XCTAssertTrue(several.pictures == one.pictures)
        XCTAssertEqual(one.reserved, alone)
        XCTAssertEqual(several.reserved, alone + (min(Self.processors, 3) - 1) * pixels * 5)
    }

    func testAFilmOnTheGraphicsCardAsksOnlyForWhatItTakesThere() throws {
        try XCTSkipUnless(try MediaDecodeFilmTests.usesCard("large.mp4"), "no graphics card decodes H.264 here")
        let alone: Int64 = 1920 * 1088 * (MDHardwareSharesMemory() ? 20 : 4) + 2 << 20, film = try play("large.mp4", room: alone, hardware: true)
        XCTAssertEqual(film.pictures.count, 20)
        XCTAssertEqual(film.reserved, alone)
    }

    func testNoPictureFromBeforeASeekComesAfterIt() throws {
        for room in [3840 * 2176 * 32 + 2 << 20, .max] as [Int64] {
            for count in 1 ... 6 {
                let film = try play("ten-bits-4k.mp4", room: room, after: count, from: 240)
                XCTAssertEqual(film.pictures.map(\.pts), [2560], "\(count)")
                XCTAssertEqual(film.status, Int(MDDecodeEnd), "\(count)")
            }
        }
    }

    func testAFilmThatKeepsMorePicturesThanItsLevelAllowsIsStopped() throws {
        let film = try play("understated.mp4")
        XCTAssertEqual(film.status, Int(MDDecodeError))
        XCTAssertLessThan(film.pictures.count, 14)
    }
}
#endif
