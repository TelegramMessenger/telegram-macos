import XCTest
@testable import ModelPreviewCore

final class ModelPreviewGeometryTests: XCTestCase {
    func testFramingUsesBoundsAcrossMeshes() throws {
        let statistics = try ModelPreviewModel(data: modelBytes([([-5, 1, 3, -2, 1, 3, -5, 5, 3], [], [], [0, 1, 2]), ([-4, 2, -9, -3, 2, -9, -3, 3, -9], [], [], [0, 1, 2])])).statistics
        XCTAssertEqual([statistics.meshCount, statistics.vertexCount, statistics.triangleCount], [2, 6, 2])
        XCTAssertEqual(statistics.center, SIMD3<Float>(-3.5, 3, -3))
        XCTAssertEqual(statistics.dimensions, SIMD3<Float>(3, 4, 12))
        XCTAssertEqual(statistics.radius, 6.5)
    }
}
