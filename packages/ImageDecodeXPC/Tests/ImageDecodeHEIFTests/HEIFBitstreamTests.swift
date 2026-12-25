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

    func testAnHEVCUnitWithAStartCodeInsideIsRefused() {
        for last: UInt8 in [0, 1, 2] {
            XCTAssertFalse(holds([Array(unit(38).prefix(3)) + [0, 0, last, 9], unit(19)]))
            var configuration = settings(sets: 1) + [32, 0, 1, 0, 6] + unit(32).prefix(2) + [0, 0, last, 9]
            configuration[22] = 2
            XCTAssertFalse(holds([unit(19)], configuration: configuration))
        }
        XCTAssertTrue(holds([Array(unit(38).prefix(3)) + [0, 0, 3, 1], unit(19)]))
    }

    func testATileAndItsSettingsHoldAtMost1024Units() {
        let fillers = [[UInt8]](repeating: unit(38), count: 1023)
        XCTAssertTrue(holds(fillers + [unit(19)]))
        XCTAssertFalse(holds(fillers + [unit(38), unit(19)]))
        func settings(arrays: Int, units: Int) -> [UInt8] {
            var configuration: [UInt8] = self.settings(sets: 1) + [32] + HEIFWriter.number(units, 2)
            configuration += (0 ..< units).flatMap { _ -> [UInt8] in HEIFWriter.number(4, 2) + unit(32) } + (2 ..< arrays).flatMap { _ -> [UInt8] in [34, 0, 0] }
            configuration[22] = UInt8(arrays)
            return configuration
        }
        XCTAssertTrue(holds([unit(19)], configuration: settings(arrays: 3, units: 1020)))
        XCTAssertFalse(holds([unit(19)], configuration: settings(arrays: 3, units: 1021)))
        XCTAssertFalse(holds([unit(19)], configuration: settings(arrays: 4, units: 1020)))
        let sequence: [UInt8] = [0x0a, 1, 0], frame: [UInt8] = [0x32, 1, 0]
        func units(_ count: Int) -> Bool {
            HEIFBitstream.holdsOnePicture(isAV1: true, configuration: [], data: sequence + [UInt8]((0 ..< count - 2).flatMap { _ -> [UInt8] in [0x2a, 1, 0] }) + frame)
        }
        XCTAssertTrue(units(1024))
        XCTAssertFalse(units(1025))
    }

    func testWhatIsNotASliceIsAtMost64KiBOfATile() {
        let header = Array(unit(39).prefix(2))
        XCTAssertTrue(holds([header + [UInt8](repeating: 1, count: 65534), unit(19)]))
        XCTAssertFalse(holds([header + [UInt8](repeating: 1, count: 65535), unit(19)]))
        XCTAssertTrue(holds([unit(19) + [UInt8](repeating: 1, count: 100_000)]))
    }

    func testAnAV1TileHoldsOnlyTheUnitsAStillPictureNeeds() {
        let sequence: [UInt8] = [0x0a, 1, 0], frame: [UInt8] = [0x32, 1, 0]
        func holds(_ data: [UInt8]) -> Bool { HEIFBitstream.holdsOnePicture(isAV1: true, configuration: [], data: data) }
        XCTAssertTrue(holds([0x12, 0] + sequence + [0x2a, 1, 0] + frame + [0x7a, 1, 0]))
        for kind: UInt8 in [0, 7, 8, 9, 14] {
            XCTAssertFalse(holds(sequence + frame + [kind << 3 | 2, 1, 0]), "\(kind)")
        }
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
