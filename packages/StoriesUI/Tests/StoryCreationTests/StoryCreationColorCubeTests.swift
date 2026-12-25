import XCTest
@testable import StoryCreation

final class StoryCreationColorCubeTests: XCTestCase {
    func testTheColourCubeStoresRedFastestAsNativeFloats() {
        let tables: [[Float]] = [[0, 0.5], [0.25, 1], [0.75, 0.125]]
        let data = StoryCreationColorSettings.colorCube(tables, dimension: 2)
        XCTAssertEqual(data.count, 2 * 2 * 2 * 4 * 4)
        let bytes = [UInt8](data)
        let floats: [Float] = stride(from: 0, to: bytes.count, by: 4).map { offset in
            Float(bitPattern: UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24)
        }
        var expected: [Float] = []
        for blue in 0 ..< 2 {
            for green in 0 ..< 2 {
                for red in 0 ..< 2 {
                    expected += [tables[0][red], tables[1][green], tables[2][blue], 1]
                }
            }
        }
        XCTAssertEqual(floats, expected)
    }
}
