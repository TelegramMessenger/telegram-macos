import PlatformServices
import SceneKit
import XCTest
@testable import PlatformMac

final class MacModelPreviewTests: XCTestCase {
    private let preview = MacModelPreview()
    private let radius = simd_length(SIMD3<Float>(2, 4, 6)) / 2

    private func cube() -> AnyObject {
        let positions: [Float] = [0,0,0, 2,0,0, 2,4,0, 0,4,0, 0,0,6, 2,0,6, 2,4,6, 0,4,6]
        let indices: [UInt32] = [0,2,1, 0,3,2, 4,5,6, 4,6,7, 0,1,5, 0,5,4, 3,6,2, 3,7,6, 0,4,7, 0,7,3, 1,2,6, 1,6,5]
        return preview.makeModel(([(positions, positions.map { $0 == 0 ? -0.577 : 0.577 }, [], indices, -1)], [], [], SIMD3(1,2,3)))
    }

    func testCenteredInteractiveModel() throws {
        let view = try XCTUnwrap(preview.makeInteractiveView() as? ModelPreviewSceneView)
        var orbit = PlatformModelCameraState(radius: radius)
        orbit.rotate(dx: 10, dy: 30)
        view.set(content: cube(), orbit: orbit, isDark: false)
        let node = try XCTUnwrap(view.scene?.rootNode.childNodes.first)
        let (low, high) = node.boundingBox
        XCTAssertEqual(simd_length(SIMD3<Float>(low) + SIMD3<Float>(high)) / 2, 0, accuracy: 0.001)
        view.isWireframe = true
        XCTAssertTrue(view.debugOptions.contains(.renderAsWireframe))
        view.isAutoRotating = true
        XCTAssertTrue(view.isPlaying)
        XCTAssertNotNil(node.action(forKey: "autoRotate"))
        view.update(lighting: .soft, isDark: true)
        XCTAssertEqual(view.lighting, .soft)
        XCTAssertTrue(view.isDark)
        view.resetCamera()
        XCTAssertEqual(view.orbit, PlatformModelCameraState(radius: radius))
        view.isAutoRotating = false
        XCTAssertFalse(view.isPlaying)
        view.set(content: nil, orbit: nil, isDark: false)
        XCTAssertNil(view.scene)
        view.set(content: NSObject(), orbit: PlatformModelCameraState(radius: radius), isDark: false)
        XCTAssertNil(view.scene)
        XCTAssertNil(view.orbit)
        let tint = PlatformColor(red: 0.94, green: 0.94, blue: 0.94)
        view.backgroundTint = tint
        XCTAssertEqual(view.backgroundTint, tint)
        XCTAssertEqual(view.backgroundColor, tint.nsColor)
        view.backgroundTint = nil
        XCTAssertNil(view.backgroundTint)
        XCTAssertEqual(view.backgroundColor, .clear)
    }

    func testGeometryBytesAreThePayloadArraysInLittleEndianOrder() throws {
        let positions: [Float] = [0, 0, 0, 1, -0.0, 2.5, -3, 4, .leastNonzeroMagnitude, 7, 8, 9]
        let normals: [Float] = [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1]
        let texcoords: [Float] = [0, 0, 1, 0, 0.5, 1, 0.25, 0.75]
        let indices: [UInt32] = [0, 1, 2, 2, 1, 3]
        let model = preview.makeModel(([(positions, normals, texcoords, indices, -1)], [], [], .zero))
        func littleEndianData(_ words: [UInt32]) -> Data {
            Data(words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } })
        }
        var geometries: [SCNGeometry] = []
        let root = try XCTUnwrap(model as? SCNNode)
        root.enumerateHierarchy { node, _ in
            if let geometry = node.geometry {
                geometries.append(geometry)
            }
        }
        XCTAssertEqual(geometries.count, 1)
        let geometry = try XCTUnwrap(geometries.first)
        XCTAssertEqual(geometry.sources(for: .vertex).first?.data, littleEndianData(positions.map(\.bitPattern)))
        XCTAssertEqual(geometry.sources(for: .normal).first?.data, littleEndianData(normals.map(\.bitPattern)))
        XCTAssertEqual(geometry.sources(for: .texcoord).first?.data, littleEndianData(texcoords.map(\.bitPattern)))
        XCTAssertEqual(geometry.elements.first?.data, littleEndianData(indices))
        XCTAssertEqual(geometry.elements.first?.primitiveCount, 2)
    }

    func testSnapshotRendersFramedModel() throws {
        let model = cube()
        let size = CGSize(width: 80, height: 60)
        guard let snapshot = preview.renderSnapshot(model: model, orbit: PlatformModelCameraState(radius: radius, aspect: 80.0 / 60), size: size, scale: 1, isDark: false) else {
            XCTFail("snapshot")
            return
        }
        let cgImage = snapshot.image as! CGImage
        XCTAssertEqual(snapshot.size, size)
        let width = cgImage.width, height = cgImage.height
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        func alpha(_ x: Int, _ y: Int) -> CGFloat { (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255 }
        XCTAssertGreaterThan(alpha(width / 2, height / 2), 200)
        XCTAssertLessThan(alpha(0, 0), 10)
        XCTAssertLessThan(alpha(width - 1, height - 1), 10)
        var covered = 0
        for y in 0 ..< height {
            for x in 0 ..< width where alpha(x, y) > 128 {
                covered += 1
            }
        }
        let ratio = Double(covered) / Double(width * height)
        XCTAssertGreaterThan(ratio, 0.15)
        XCTAssertLessThan(ratio, 0.9)
    }

    func testRenderedSnapshotCostMatchesItsPixels() throws {
        let mesh: PlatformModelMesh = ([0,0,0, 1,0,0, 0,1,0], [0,0,1, 0,0,1, 0,0,1], [], [0,1,2], -1)
        let model = preview.makeModel(([mesh], [], [], SIMD3(0.5, 0.5, 0)))
        let snapshot = try XCTUnwrap(preview.renderSnapshot(model: model, orbit: PlatformModelCameraState(radius: sqrt(0.5), aspect: 1.5), size: CGSize(width: 300, height: 200), scale: 2, isDark: false))
        let cgImage = snapshot.image as! CGImage
        XCTAssertEqual(snapshot.size, CGSize(width: 300, height: 200))
        XCTAssertEqual(snapshot.pixelsWide, 600)
        XCTAssertEqual(snapshot.pixelsHigh, 400)
        XCTAssertEqual(snapshot.byteCost, 600 * 400 * 4)
        XCTAssertEqual(cgImage.width, 600)
        XCTAssertEqual(cgImage.height, 400)
    }

    func testInvalidSnapshotModelReturnsNil() throws {
        XCTAssertNil(preview.renderSnapshot(model: NSObject(), orbit: PlatformModelCameraState(radius: radius), size: CGSize(width: 80, height: 60), scale: 1, isDark: false))
    }

    func testStageAppliesOrbitToCamera() throws {
        let model = cube()
        var orbit = PlatformModelCameraState(radius: radius)
        let stage = try XCTUnwrap(MacModelStage(model: model, orbit: orbit, isDark: true))
        XCTAssertEqual(simd_distance(stage.cameraNode.simdPosition, orbit.position), 0, accuracy: 0.0001)
        orbit.rotate(dx: 40, dy: 25)
        orbit.zoom(scale: 1.5)
        stage.apply(orbit: orbit)
        XCTAssertEqual(simd_distance(stage.cameraNode.simdPosition, orbit.position), 0, accuracy: 0.0001)
        let forward = stage.cameraNode.simdWorldFront
        XCTAssertEqual(simd_dot(simd_normalize(forward), -orbit.direction), 1, accuracy: 0.001)
        stage.update(lighting: .dramatic, isDark: false)
        XCTAssertEqual(stage.lighting, .dramatic)
        XCTAssertNotNil(stage.scene.lightingEnvironment.contents)
    }
}
