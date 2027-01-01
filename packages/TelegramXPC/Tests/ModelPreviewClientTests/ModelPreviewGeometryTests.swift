import XCTest
@testable import ModelPreviewCore

final class ModelPreviewGeometryTests: XCTestCase {
    func testFramingUsesBoundsAcrossMeshes() throws {
        let model = try ModelPreviewModel(data: modelBytes([([-5, 1, 3, -2, 1, 3, -5, 5, 3], [], [], [0, 1, 2]), ([-4, 2, -9, -3, 2, -9, -3, 3, -9], [], [], [0, 1, 2])]))
        XCTAssertEqual([model.summary.meshes, model.summary.vertices, model.summary.triangles], [2, 6, 2])
        XCTAssertEqual((model.summary.lower + model.summary.upper) / 2, SIMD3<Float>(-3.5, 3, -3))
        XCTAssertEqual(model.dimensions, SIMD3<Float>(3, 4, 12))
        XCTAssertEqual(model.radius, 6.5)
    }
}
