#if !os(macOS)
import Foundation
import MediaDecodeSession
import PlatformServices
import XCTest

final class MediaDecodeLargeFilmTests: XCTestCase {
    private struct Picture: Equatable {
        let pts: Int64
        let planes: [Data]
    }

    private static let processors = Int64(ProcessInfo.processInfo.activeProcessorCount)
    private static var room = Int64.max
    private static var reserved: Int64 = 0

    private func play(_ name: String, room: Int64 = .max, hardware: Bool = false, editPixels: Int32 = 0, after count: Int = 0, from milliseconds: Int64? = nil) throws -> (pictures: [Picture], status: Int, reserved: Int64) {
        Self.room = room
        Self.reserved = 0
        var options = MDSessionOptions(), frame = MDSessionFrame()
        (options.video, options.hardware, options.editPixels) = (true, hardware, editPixels)
        options.reserveWorking = { _, bytes in
            guard bytes <= MediaDecodeLargeFilmTests.room else { return false }
            MediaDecodeLargeFilmTests.reserved = bytes
            return true
        }
        return try MediaDecodeSessionTests.withSession(MediaDecodeHelperTestCase.film(name), options) { session in
            let session = try XCTUnwrap(session)
            for _ in 0 ..< count { XCTAssertEqual(Int(MDSessionRead(session, &frame)), Int(MDDecodeFrame)) }
            if let milliseconds { XCTAssertTrue(MDSessionSeek(session, milliseconds, 1000)) }
            var pictures: [Picture] = [], status = 0, retries = 0
            while true {
                status = Int(MDSessionRead(session, &frame))
                if status == Int(MDDecodeBackpressure), editPixels > 0, retries == 0 {
                    retries += 1
                    continue
                }
                guard status == Int(MDDecodeFrame) else { break }
                let width = Int(frame.width), height = Int(frame.height), sample = frame.layout.tenBit ? 2 : 1
                let planes = (0 ..< Int(frame.layout.planeCount)).map { plane -> Data in
                    let row = (plane == 1 ? (width + 1) / 2 * 2 : width) * sample, rows = plane == 1 ? (height + 1) / 2 : height
                    var bytes = [UInt8](repeating: 0, count: row * rows)
                    XCTAssertTrue(MDSessionCopyPlane(session, Int32(plane), &bytes, row, bytes.count))
                    return Data(bytes)
                }
                pictures.append(Picture(pts: frame.pts, planes: planes))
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
        let several = try play("ten-bits-4k.mp4"), one = try play("ten-bits-4k.mp4", room: pixels * 32 + 2 << 20), edited = try play("ten-bits-4k.mp4", editPixels: .max), still = try play("ten-bits-4k.mp4", editPixels: 1)
        XCTAssertEqual(one.pictures.count, 6)
        for (film, threads) in [(one, 1), (edited, 1), (several, 3), (still, 3)] as [(([Picture], Int, Int64), Int64)] {
            XCTAssertEqual(film.1, Int(MDDecodeEnd))
            XCTAssertTrue(film.0 == one.pictures)
            XCTAssertEqual(film.2, alone + (min(Self.processors, threads) - 1) * pixels * 5)
        }
    }

    func testA4KFilmStartsOnceMoreWhenItKeepsManyPictures() throws {
        let pixels: Int64 = 3840 * 2176, few: Int64 = 3904 * 2240 * 18 + 2 << 20, many = pixels * 32 + 2 << 20
        for (name, written, room, reserved, count) in [("plain-4k.mp4", .max, .max, few, 12), ("plain-4k.mp4", 1, .max, few + (min(Self.processors, 4) - 1) * pixels * 4, 12), ("plain-4k.mp4", 1, few, few, 12),
                                                       ("eight-pictures-4k.mp4", .max, .max, many, 16), ("many-pictures-4k.mp4", .max, many, many, 24)] as [(String, Int32, Int64, Int64, Int)] {
            let edited = try play(name, room: room, editPixels: written)
            XCTAssertEqual(edited.status, Int(MDDecodeEnd), name)
            XCTAssertEqual(edited.reserved, reserved, name)
            XCTAssertEqual(edited.pictures.count, count, name)
            XCTAssertTrue(edited.pictures == (try play(name).pictures), name)
        }
    }

    func testAnExportIsToldWhatItsFilmTakes() throws {
        for name in ["large.mp4", "upright.mp4", "plain-4k.mp4", "ten-bits-hd.mp4"] {
            var options = MDSessionOptions()
            (options.video, options.editPixels) = (true, 1)
            options.reserveWorking = { _, bytes in
                MediaDecodeLargeFilmTests.reserved = bytes + MDDecoderReservingOutputBytes()
                return true
            }
            let told = try MediaDecodeSessionTests.withSession(MediaDecodeHelperTestCase.film(name), options) { MDSessionGetInfo(try XCTUnwrap($0)).exportBytes }
            XCTAssertEqual(told, Self.reserved, name)
        }
    }

    func testACutInAFilmThatKeepsManyPicturesShowsTheRightOnes() throws {
        let whole = try play("eight-pictures-4k.mp4", editPixels: .max).pictures
        for index in 1 ..< 16 {
            let cut = try play("eight-pictures-4k.mp4", editPixels: .max, from: Int64(index) * 40).pictures
            XCTAssertTrue(cut.allSatisfy(whole.contains), "\(index)")
            XCTAssertEqual(cut.suffix(16 - index), whole.suffix(16 - index), "\(index)")
        }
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
        XCTAssertTrue(try play("understated.mp4", editPixels: 1).pictures == film.pictures)
    }
}
#endif
