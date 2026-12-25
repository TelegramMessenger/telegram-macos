import ImageDecodeHEIF
import XCTest

final class HEIFBitstreamTests: XCTestCase {
    private func unit(_ kind: UInt8, first: Bool = true) -> [UInt8] { [kind << 1, 1, first ? 0x80 : 0, 0] }

    private func settings(sets: Int, version: UInt8 = 1) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 23)
        (bytes[0], bytes[21], bytes[22]) = (version, 3, 1)
        return bytes + [33] + HEIFWriter.number(sets, 2) + (0 ..< sets).flatMap { _ in HEIFWriter.number(4, 2) + unit(33) }
    }

    private func holds(_ units: [[UInt8]], configuration: [UInt8]? = nil) -> Bool {
        let data = units.flatMap { HEIFWriter.number($0.count, 4) + $0 }
        return HEIFBitstream.holdsOnePicture(isAV1: false, configuration: configuration ?? settings(sets: 1), data: data)
    }

    func testAnHEVCTileIsOnePictureWithoutItsOwnParameterSets() {
        XCTAssertTrue(holds([unit(39), unit(19), unit(19, first: false)]))
        XCTAssertFalse(holds([unit(19), unit(19)]))
        XCTAssertFalse(holds([unit(33), unit(19)]))
        XCTAssertFalse(holds([unit(19)], configuration: settings(sets: 2)))
        XCTAssertFalse(holds([unit(19)], configuration: settings(sets: 1, version: 0)))
        XCTAssertFalse(holds([]))
        XCTAssertFalse(HEIFBitstream.holdsOnePicture(isAV1: false, configuration: settings(sets: 1), data: [0, 0, 0, 9, 38, 1, 128]))
    }

    func testAnAV1TileIsOneFrame() {
        let sequence: [UInt8] = [0x0a, 1, 0], frame: [UInt8] = [0x32, 1, 0]
        func holds(_ data: [UInt8]) -> Bool { HEIFBitstream.holdsOnePicture(isAV1: true, configuration: [], data: data) }
        XCTAssertTrue(holds(sequence + frame))
        XCTAssertFalse(holds(sequence + frame + frame))
        XCTAssertFalse(holds(sequence))
        XCTAssertFalse(holds([0x32, 9, 0]))
        XCTAssertFalse(holds([0x32, 0x80]))
    }
}
