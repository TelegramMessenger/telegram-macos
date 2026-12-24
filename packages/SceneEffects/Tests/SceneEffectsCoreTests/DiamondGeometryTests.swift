import Foundation
import XCTest
#if canImport(simd)
import simd
#endif
@testable import SceneEffectsCore

final class DiamondGeometryTests: XCTestCase {
    private static let data = DiamondRenderData()

    private func length(_ value: SIMD4<Float>) -> Float {
        (value.x * value.x + value.y * value.y + value.z * value.z).squareRoot()
    }

    func testArchiveKeepsEveryValue() throws {
        let archive = try Self.data.archived()
        let restored = try XCTUnwrap(DiamondRenderData(archive: archive))
        XCTAssertEqual(try restored.archived().count, archive.count)
        XCTAssertEqual(restored.geometry.vertices.map { [$0.position, $0.normal, $0.surface] }, Self.data.geometry.vertices.map { [$0.position, $0.normal, $0.surface] })
        XCTAssertEqual(restored.geometry.planes, Self.data.geometry.planes)
        XCTAssertEqual(restored.sparkles.main.map { [$0.contours, $0.material] }, Self.data.sparkles.main.map { [$0.contours, $0.material] })
        XCTAssertEqual(restored.anchors.map { [$0.position, $0.normal] }, Self.data.anchors.map { [$0.position, $0.normal] })
        XCTAssertEqual(restored.facetProjection, Self.data.facetProjection)
        XCTAssertEqual(restored.lensVertices, Self.data.lensVertices)
        XCTAssertNil(DiamondRenderData(archive: archive.dropLast(8)))
        XCTAssertNil(DiamondRenderData(archive: Data()))
    }

    func testCutPlanesEncloseTheCenter() {
        let planes = Self.data.geometry.planes
        XCTAssertEqual(planes.count, 17)
        for plane in planes {
            XCTAssertEqual(length(plane), 1, accuracy: 0.00001)
            XCTAssertLessThan(plane.y * -0.12 + plane.w, 0)
        }
        XCTAssertEqual(planes[0].y, 1, accuracy: 0.00001)
        XCTAssertEqual(planes[0].w, -0.583526, accuracy: 0.00001)
    }

    func testMeshIsClosed() {
        let vertices = Self.data.geometry.vertices
        XCTAssertTrue(vertices.count.isMultiple(of: 3))
        var edges: [Set<SIMD3<Int32>>: Int] = [:]
        var volume: Float = 0
        for start in stride(from: 0, to: vertices.count, by: 3) {
            let corners = (0 ..< 3).map { vertices[start + $0].position }
            let keys = corners.map { SIMD3(Int32(($0.x * 20000).rounded()), Int32(($0.y * 20000).rounded()), Int32(($0.z * 20000).rounded())) }
            XCTAssertEqual(Set(keys).count, 3)
            for index in 0 ..< 3 { edges[[keys[index], keys[(index + 1) % 3]], default: 0] += 1 }
            let (a, b, c) = (corners[0], corners[1], corners[2])
            volume += (a.x * (b.y * c.z - b.z * c.y) + a.y * (b.z * c.x - b.x * c.z) + a.z * (b.x * c.y - b.y * c.x)) / 6
        }
        XCTAssertTrue(edges.values.allSatisfy { $0 == 2 })
        XCTAssertGreaterThan(volume, 0)
        for vertex in vertices { XCTAssertEqual(length(vertex.normal), 1, accuracy: 0.0001) }
    }

    func testRotationAppliesYawThenPitch() {
        let quarter = Float.pi / 2
        for (x, y, expected) in [(Float(0), quarter, SIMD4<Float>(1, 0, 0, 1)), (quarter, 0, SIMD4(0, -1, 0, 1)), (quarter, quarter, SIMD4(1, 0, 0, 1))] {
            let turned = DiamondMath.rotation(x: x, y: y) * SIMD4<Float>(0, 0, 1, 1)
            for index in 0 ..< 4 { XCTAssertEqual(turned[index], expected[index], accuracy: 0.00001) }
        }
        let matrix = DiamondMath.rotation(x: 0.4, y: -1.1)
        let point = SIMD4<Float>(0.3, -0.7, 0.2, 1)
        let restored = matrix.transpose * (matrix * point)
        for index in 0 ..< 4 { XCTAssertEqual(restored[index], point[index], accuracy: 0.00001) }
    }

    #if canImport(simd)
    func testMatricesMatchAppleSIMD() {
        XCTAssertEqual(MemoryLayout<DiamondMatrix>.stride, MemoryLayout<simd_float4x4>.stride)
        func check(_ matrix: DiamondMatrix, _ apple: simd_float4x4, line: UInt = #line) {
            let ours = [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3]
            let theirs = [apple.columns.0, apple.columns.1, apple.columns.2, apple.columns.3]
            for (a, b) in zip(ours, theirs) {
                for index in 0 ..< 4 { XCTAssertEqual(a[index], b[index], accuracy: 1e-6, line: line) }
            }
        }
        let point = SIMD4<Float>(0.3, -0.7, 0.2, 1)
        for x in stride(from: -Float.pi, through: .pi, by: .pi / 12) {
            for y in stride(from: -Float.pi, through: .pi, by: .pi / 12) {
                let ours = DiamondMath.rotation(x: x, y: y)
                let apple = simd_float4x4(simd_quatf(angle: x, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: y, axis: SIMD3(0, 1, 0)))
                check(ours, apple)
                check(ours.transpose, apple.transpose)
                check(ours * ours.transpose, apple * apple.transpose)
                let (a, b) = (ours * point, apple * point)
                for index in 0 ..< 4 { XCTAssertEqual(a[index], b[index], accuracy: 1e-6) }
            }
        }
    }
    #endif

    func testLensHullUsesColumnMajorShaderProjectionAndInwardPlanes() throws {
        let identity = DiamondMath.rotation(x: 0, y: 0), size = SIMD2<Float>(2, 1)
        var translate = identity
        translate.columns.3 = SIMD4(2, 3, 0, 1)
        var scale = identity
        scale.columns.0.x = 2
        let transform = scale * translate
        XCTAssertEqual(transform * SIMD4(1, 0, 0, 1), SIMD4(6, 3, 0, 1))
        XCTAssertEqual(MemoryLayout<DiamondMatrix>.stride, 64)
        XCTAssertEqual(MemoryLayout<DiamondMatrix>.alignment, 16)
        XCTAssertEqual([MemoryLayout<DiamondMatrix>.offset(of: \.columns.0), MemoryLayout<DiamondMatrix>.offset(of: \.columns.1),
                        MemoryLayout<DiamondMatrix>.offset(of: \.columns.2), MemoryLayout<DiamondMatrix>.offset(of: \.columns.3)], [0, 16, 32, 48])
        let corners: [SIMD4<Float>] = [SIMD4(-1, -1, 0, 1), SIMD4(1, 1, 0, 1), SIMD4(1, -1, 0, 1), SIMD4(-1, 1, 0, 1)]
        let hull = try XCTUnwrap(DiamondLensHull(vertices: corners + [corners[0], SIMD4(0, 0, 0, 1)], transform: transform, halfSize: size))
        XCTAssertEqual(hull.center, SIMD2(8, -3))
        XCTAssertEqual(hull.radius, 0.96 * Float(17).squareRoot(), accuracy: 1e-5)
        XCTAssertEqual(hull.edges.count, 4)
        for edge in hull.edges {
            XCTAssertEqual(hypot(edge.x, edge.y), 1, accuracy: 1e-6)
            let distance = edge.x * hull.center.x + edge.y * hull.center.y + edge.z
            XCTAssertEqual(distance, edge.x == 0 ? 0.96 : 3.84, accuracy: 1e-5)
        }
        XCTAssertNil(DiamondLensHull(vertices: Array(corners.prefix(2)), transform: transform, halfSize: size))
        let ring = (0 ..< 192).map { i in
            let angle = Float(i) * .pi / 96
            return SIMD4<Float>(cos(angle), sin(angle), 0, 1)
        }
        XCTAssertEqual(DiamondLensHull(vertices: ring, transform: identity, halfSize: size)?.edges.count, 128)
    }

    func testCameraRayMeetsTheProjectedPoint() {
        let point = SIMD2<Float>(0.35, -0.6)
        let ray = DiamondMath.cameraRay(at: point)
        XCTAssertEqual(length(ray.direction), 1, accuracy: 0.00001)
        for distance: Float in [4, 5.5, 7] {
            let projected = DiamondMath.cameraPoint(ray.origin + ray.direction * distance)
            XCTAssertEqual(projected.x, point.x, accuracy: 0.00001)
            XCTAssertEqual(projected.y, point.y, accuracy: 0.00001)
        }
    }

    func testSparklesSitOnTheSurfaceAndSilhouetteStaysPositive() {
        let data = Self.data
        XCTAssertEqual(data.anchors.count, 8)
        for anchor in data.anchors {
            XCTAssertEqual(length(anchor.normal), 1, accuracy: 0.0001)
            for plane in data.geometry.planes {
                XCTAssertLessThan(plane.x * anchor.position.x + plane.y * anchor.position.y + plane.z * anchor.position.z + plane.w, 0.02)
            }
        }
        for yaw in stride(from: Float(-3), through: 3, by: 0.25) {
            XCTAssertGreaterThan(data.silhouette.horizontalScale(yaw: yaw, pitch: DiamondMotion.referencePitch), 0.8)
        }
        XCTAssertEqual(data.silhouette.horizontalScale(yaw: 0, pitch: 0), 1, accuracy: 0.0001)
    }
}
