import XCTest
@testable import ModelPreviewCore

final class ModelPreviewGeometryTests: XCTestCase {
    func testFramingUsesBoundsAcrossMeshes() throws {
        let first = ModelPreviewPayload.Mesh(positions: [-5, 1, 3, -2, 1, 3, -5, 5, 3], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)
        let second = ModelPreviewPayload.Mesh(positions: [-4, 2, -9, -3, 2, -9, -3, 3, -9], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)
        let payload = ModelPreviewPayload(meshes: [first, second], materials: [], textures: [])
        let statistics = try XCTUnwrap(ModelPreviewStatistics(payload: payload))
        XCTAssertEqual(statistics.center, SIMD3<Float>(-3.5, 3, -3))
        XCTAssertEqual(statistics.dimensions, SIMD3<Float>(3, 4, 12))
        XCTAssertEqual(statistics.radius, 6.5)
    }

    func testSharedVerticesWeightNormalsByTriangleArea() {
        let positions: [Float] = [0, 0, 0, 0, 2, 0, 0, 0, 3, 4, 0, 0]
        let normals = ModelPreviewGeometry.computeNormals(positions: positions, indices: [0, 1, 2, 0, 3, 1])
        XCTAssertEqual(normals, [0.6, 0, 0.8, 0.6, 0, 0.8, 1, 0, 0, 0, 0, 1])
    }

    func testWindingReversesNormalsAndOpposingFacesCancel() {
        let positions: [Float] = [1, 2, 3, 2, 3, 3, 1, 3, 4]
        let component = 1 / Float(3).squareRoot()
        let forward = ModelPreviewGeometry.computeNormals(positions: positions, indices: [0, 1, 2])
        let reverse = ModelPreviewGeometry.computeNormals(positions: positions, indices: [0, 2, 1])
        XCTAssertEqual(Array(forward.prefix(3)), [component, -component, component])
        XCTAssertEqual(reverse, forward.map { -$0 })
        let both = ModelPreviewGeometry.computeNormals(positions: positions, indices: [0, 1, 2, 0, 2, 1])
        XCTAssertEqual(both, [0, 1, 0, 0, 1, 0, 0, 1, 0])
    }

    func testUnusableFacesDoNotAffectValidNeighbors() {
        let positions: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0, .infinity, 0, 0]
        let indices: [UInt32] = [0, 0, 1, 0, 2, 3, 0, 1, .max, 0, 1, 2, 1, 2]
        let normals = ModelPreviewGeometry.computeNormals(positions: positions, indices: indices)
        XCTAssertEqual(normals, [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 1, 0])
    }
}
