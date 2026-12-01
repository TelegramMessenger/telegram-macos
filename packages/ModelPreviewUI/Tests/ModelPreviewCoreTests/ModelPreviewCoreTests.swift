import XCTest
import simd
import SceneKit
import Metal
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewCoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ModelPreviewCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func load(_ url: URL) throws -> ModelPreviewModel {
        let payload = try ModelPreviewImporter.importPayload(url: url, limits: .standard)
        let decoded = try ModelPreviewPayload.decode(payload.encoded(), limits: .standard)
        XCTAssertEqual(decoded, payload)
        return try ModelPreviewModel(payload: decoded)
    }

    private func write(_ text: String, name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private let cubeVertices: [SIMD3<Float>] = [
        SIMD3(0, 0, 0), SIMD3(2, 0, 0), SIMD3(2, 4, 0), SIMD3(0, 4, 0),
        SIMD3(0, 0, 6), SIMD3(2, 0, 6), SIMD3(2, 4, 6), SIMD3(0, 4, 6),
    ]

    private let cubeTriangles: [(Int, Int, Int)] = [
        (0, 2, 1), (0, 3, 2),
        (4, 5, 6), (4, 6, 7),
        (0, 1, 5), (0, 5, 4),
        (3, 6, 2), (3, 7, 6),
        (0, 4, 7), (0, 7, 3),
        (1, 2, 6), (1, 6, 5),
    ]

    private func objCube() -> String {
        var lines = cubeVertices.map { "v \($0.x) \($0.y) \($0.z)" }
        lines += cubeTriangles.map { "f \($0.0 + 1) \($0.1 + 1) \($0.2 + 1)" }
        return lines.joined(separator: "\n") + "\n"
    }

    private func stlCube() -> String {
        var lines = ["solid cube"]
        for triangle in cubeTriangles {
            let a = cubeVertices[triangle.0], b = cubeVertices[triangle.1], c = cubeVertices[triangle.2]
            let normal = simd_normalize(simd_cross(b - a, c - a))
            lines.append("facet normal \(normal.x) \(normal.y) \(normal.z)")
            lines.append("outer loop")
            for vertex in [a, b, c] {
                lines.append("vertex \(vertex.x) \(vertex.y) \(vertex.z)")
            }
            lines.append("endloop")
            lines.append("endfacet")
        }
        lines.append("endsolid cube")
        return lines.joined(separator: "\n") + "\n"
    }

    private func plyCube() -> String {
        var lines = ["ply", "format ascii 1.0", "element vertex \(cubeVertices.count)", "property float x", "property float y", "property float z", "element face \(cubeTriangles.count)", "property list uchar int vertex_indices", "end_header"]
        lines += cubeVertices.map { "\($0.x) \($0.y) \($0.z)" }
        lines += cubeTriangles.map { "3 \($0.0) \($0.1) \($0.2)" }
        return lines.joined(separator: "\n") + "\n"
    }

    private func usdaCube() -> String {
        let points = cubeVertices.map { "(\($0.x), \($0.y), \($0.z))" }.joined(separator: ", ")
        let indices = cubeTriangles.map { "\($0.0), \($0.1), \($0.2)" }.joined(separator: ", ")
        let counts = cubeTriangles.map { _ in "3" }.joined(separator: ", ")
        return """
        #usda 1.0
        (
            defaultPrim = "Cube"
            upAxis = "Y"
        )

        def Mesh "Cube"
        {
            int[] faceVertexCounts = [\(counts)]
            int[] faceVertexIndices = [\(indices)]
            point3f[] points = [\(points)]
        }

        """
    }

    private func assertCube(_ model: ModelPreviewModel, file: StaticString = #filePath, line: UInt = #line) {
        let stats = model.statistics
        XCTAssertGreaterThanOrEqual(stats.meshCount, 1, file: file, line: line)
        XCTAssertEqual(stats.triangleCount, 12, file: file, line: line)
        XCTAssertGreaterThanOrEqual(stats.vertexCount, 8, file: file, line: line)
        XCTAssertEqual(stats.dimensions.x, 2, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(stats.dimensions.y, 4, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(stats.dimensions.z, 6, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(stats.center.x, 1, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(stats.center.y, 2, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(stats.center.z, 3, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(model.radius, simd_length(SIMD3<Float>(2, 4, 6)) / 2, accuracy: 0.001, file: file, line: line)

        let node = model.makeContentNode()
        guard let centered = ModelPreviewStatistics.measure(node) else {
            XCTFail("centered bounds", file: file, line: line)
            return
        }
        XCTAssertEqual(simd_length(centered.center), 0, accuracy: 0.001, file: file, line: line)
    }

    func testLoadsObjCube() throws {
        let url = try write(objCube(), name: "cube.obj")
        assertCube(try load(url))
    }

    func testLoadsStlCube() throws {
        let url = try write(stlCube(), name: "cube.stl")
        assertCube(try load(url))
    }

    func testLoadsPlyCube() throws {
        let url = try write(plyCube(), name: "cube.ply")
        assertCube(try load(url))
    }

    func testLoadsUsdaCube() throws {
        let url = try write(usdaCube(), name: "cube.usda")
        assertCube(try load(url))
    }

    func testRejectsUnsupportedExtension() throws {
        let url = try write("hello", name: "file.txt")
        XCTAssertThrowsError(try load(url))
    }

    func testRejectsGarbage() throws {
        let url = try write("not a model", name: "broken.obj")
        XCTAssertThrowsError(try load(url))
    }

    func testPreparedURLAddsExtension() throws {
        let source = try write(objCube(), name: "resource-without-extension")
        let prepared = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: "test-\(UUID().uuidString)")
        XCTAssertEqual(prepared.pathExtension, "obj")
        XCTAssertEqual(prepared.deletingPathExtension().lastPathComponent, "My Cube")
        XCTAssertTrue(FileManager.default.fileExists(atPath: prepared.path))
        let again = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: prepared.deletingLastPathComponent().lastPathComponent)
        XCTAssertEqual(again, prepared)
        assertCube(try load(prepared))
        try? FileManager.default.removeItem(at: prepared.deletingLastPathComponent())
    }

    func testPreparedURLKeepsAFileThatAlreadyHasTheExtension() throws {
        let source = try write(objCube(), name: "My Cube.OBJ")
        let prepared = try ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: "My Cube.obj", fileExtension: "obj", key: "test-\(UUID().uuidString)")
        XCTAssertEqual(prepared.path, source.path)
    }

    func testFormatDetection() {
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: "Robot.USDZ", mimeType: "application/octet-stream"), "usdz")
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: "part.stl", mimeType: nil), "stl")
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: nil, mimeType: "model/vnd.usdz+zip"), "usdz")
        XCTAssertEqual(ModelPreviewFormat.fileExtension(fileName: "noext", mimeType: "model/obj"), "obj")
        XCTAssertNil(ModelPreviewFormat.fileExtension(fileName: "photo.jpg", mimeType: "model/obj"))
        XCTAssertNil(ModelPreviewFormat.fileExtension(fileName: "scene.glb", mimeType: "model/gltf-binary"))
        for ext in ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply"] {
            XCTAssertTrue(ModelPreviewFormat.canPreview(fileName: "a.\(ext)", mimeType: nil), ext)
        }
    }

    func testFramingFitsSphereInFrustum() {
        let radius: Float = 2
        let fov: Float = 40
        for aspect: Float in [0.5, 1, 2] {
            let distance = ModelPreviewOrbit.framingDistance(radius: radius, fieldOfView: fov, aspect: aspect, margin: 1)
            let vertical = fov * .pi / 180
            let horizontal = 2 * atan(tan(vertical / 2) * aspect)
            let narrowest = min(vertical, horizontal)
            XCTAssertEqual(sin(narrowest / 2) * distance, radius, accuracy: 0.0001)
        }
        XCTAssertGreaterThan(ModelPreviewOrbit.framingDistance(radius: 1, fieldOfView: 40, aspect: 0.5), ModelPreviewOrbit.framingDistance(radius: 1, fieldOfView: 40, aspect: 2))
    }

    func testOrbitPositionKeepsDistanceAndClampsPitch() {
        var orbit = ModelPreviewOrbit(radius: 1, fieldOfView: 35, aspect: 1.5)
        XCTAssertEqual(simd_length(orbit.position - orbit.target), orbit.distance, accuracy: 0.0001)
        orbit.rotate(dx: 120, dy: 10_000)
        XCTAssertLessThanOrEqual(orbit.pitch, ModelPreviewOrbit.maxPitch)
        XCTAssertEqual(simd_length(orbit.position - orbit.target), orbit.distance, accuracy: 0.0001)
        XCTAssertEqual(simd_dot(orbit.right, orbit.direction), 0, accuracy: 0.0001)
        XCTAssertEqual(simd_dot(orbit.up, orbit.direction), 0, accuracy: 0.0001)
        orbit.rotate(dx: 0, dy: -100_000)
        XCTAssertGreaterThanOrEqual(orbit.pitch, -ModelPreviewOrbit.maxPitch)
    }

    func testZoomIsClampedAndResetRestoresFraming() {
        var orbit = ModelPreviewOrbit(radius: 1, fieldOfView: 35, aspect: 1)
        let framed = orbit.distance
        orbit.zoom(scale: 1000)
        XCTAssertEqual(orbit.distance, orbit.minDistance, accuracy: 0.0001)
        orbit.zoom(scale: 0.0001)
        XCTAssertEqual(orbit.distance, orbit.maxDistance, accuracy: 0.0001)
        orbit.zoom(scale: .nan)
        XCTAssertEqual(orbit.distance, orbit.maxDistance, accuracy: 0.0001)
        orbit.pan(dx: 50, dy: 20, viewHeight: 200)
        XCTAssertNotEqual(orbit.target, .zero)
        orbit.rotate(dx: 30, dy: 30)
        orbit.reset()
        XCTAssertEqual(orbit.distance, framed, accuracy: 0.0001)
        XCTAssertEqual(orbit.target, .zero)
        XCTAssertEqual(orbit.yaw, ModelPreviewOrbit.defaultYaw)
    }

    func testRefitKeepsZoomFactor() {
        var orbit = ModelPreviewOrbit(radius: 1, fieldOfView: 35, aspect: 1)
        orbit.zoom(scale: 2)
        let factor = orbit.zoomFactor
        orbit.refit(aspect: 0.5)
        XCTAssertEqual(orbit.zoomFactor, factor, accuracy: 0.0001)
    }

    func testDegenerateRadiusFallsBack() {
        let orbit = ModelPreviewOrbit(radius: 0, fieldOfView: 35, aspect: 1)
        XCTAssertEqual(orbit.radius, 1)
        XCTAssertTrue(orbit.distance.isFinite)
    }

    func testSnapshotRendersFramedModel() throws {
        let url = try write(objCube(), name: "render.obj")
        let model = try load(url)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        let size = CGSize(width: 80, height: 60)
        guard let image = ModelPreviewStage.renderSnapshot(model: model, size: size, scale: 1, isDark: false, renderer: renderer), let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            XCTFail("snapshot")
            return
        }
        XCTAssertEqual(image.size, size)
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        func alpha(_ x: Int, _ y: Int) -> UInt8 {
            return pixels[(y * width + x) * 4 + 3]
        }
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

    func testStageAppliesOrbitToCamera() throws {
        let url = try write(objCube(), name: "stage.obj")
        let model = try load(url)
        var orbit = ModelPreviewOrbit(radius: model.radius, aspect: 1)
        let stage = ModelPreviewStage(model: model, orbit: orbit, isDark: true)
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
