import XCTest
import simd
import SceneKit
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewPayloadTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ModelPreviewPayloadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func samplePayload() -> ModelPreviewPayload {
        let triangle = ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [0, 0, 1, 0, 0, 1, 0, 0, 1], texcoords: [0, 0, 1, 0, 0, 1], indices: [0, 1, 2], material: 1)
        let quad = ModelPreviewPayload.Mesh(positions: [0, 0, 1, 1, 0, 1, 1, 1, 1, 0, 1, 1], normals: [], texcoords: [], indices: [0, 1, 2, 0, 2, 3], material: -1)
        let materials = [
            ModelPreviewPayload.Material(color: SIMD4(1, 0.5, 0.25, 1), metalness: 0.2, roughness: 0.7, texture: -1, lighting: .physicallyBased, isDoubleSided: false),
            ModelPreviewPayload.Material(color: SIMD4(1, 1, 1, 0.5), metalness: 0, roughness: 0.5, texture: 0, lighting: .blinn, isDoubleSided: true),
        ]
        let texture = ModelPreviewPayload.Texture(width: 2, height: 2, pixels: Data([255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]))
        return ModelPreviewPayload(meshes: [triangle, quad], materials: materials, textures: [texture])
    }

    private func patched(_ data: Data, at offset: Int, value: UInt32) -> Data {
        var data = data
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            data.replaceSubrange(offset ..< offset + 4, with: bytes)
        }
        return data
    }

    private func meshHeaderOffset(_ payload: ModelPreviewPayload, mesh: Int) -> Int {
        var offset = 20 + payload.materials.count * 36
        for texture in payload.textures {
            offset += 8 + texture.pixels.count
        }
        for index in 0 ..< mesh {
            let value = payload.meshes[index]
            offset += 16 + (value.positions.count + value.normals.count + value.texcoords.count + value.indices.count) * 4
        }
        return offset
    }

    func testRoundTripKeepsEverything() throws {
        let payload = samplePayload()
        let decoded = try ModelPreviewPayload.decode(payload.encoded(), limits: .standard)
        XCTAssertEqual(decoded, payload)
        let model = try ModelPreviewModel(payload: decoded)
        XCTAssertEqual(model.statistics.meshCount, 2)
        XCTAssertEqual(model.statistics.vertexCount, 7)
        XCTAssertEqual(model.statistics.triangleCount, 3)
        XCTAssertEqual(model.statistics.dimensions, SIMD3<Float>(1, 1, 1))
    }

    func testEveryTruncationIsRejected() {
        let data = samplePayload().encoded()
        for length in 0 ..< data.count {
            XCTAssertThrowsError(try ModelPreviewPayload.decode(data.prefix(length), limits: .standard), "length \(length)")
        }
    }

    func testTrailingBytesAreRejected() {
        var data = samplePayload().encoded()
        data.append(0)
        XCTAssertThrowsError(try ModelPreviewPayload.decode(data, limits: .standard))
    }

    func testDecodesFromSlice() throws {
        let payload = samplePayload()
        let data = Data([1, 2, 3]) + payload.encoded()
        XCTAssertEqual(try ModelPreviewPayload.decode(data.dropFirst(3), limits: .standard), payload)
    }

    func testHugeCountsFailBeforeAllocating() {
        let payload = samplePayload()
        let data = payload.encoded()
        let mesh = meshHeaderOffset(payload, mesh: 0)
        for value in [UInt32.max, UInt32(Int32.max), 1_500_001] {
            XCTAssertThrowsError(try ModelPreviewPayload.decode(patched(data, at: mesh, value: value), limits: .standard))
            XCTAssertThrowsError(try ModelPreviewPayload.decode(patched(data, at: mesh + 4, value: value), limits: .standard))
        }
        XCTAssertThrowsError(try ModelPreviewPayload.decode(patched(data, at: 8, value: .max), limits: .standard)) { error in
            XCTAssertEqual(error as? ModelPreviewPayloadError, .limitExceeded)
        }
        XCTAssertThrowsError(try ModelPreviewPayload.decode(patched(data, at: 20 + 2 * 36, value: 4096), limits: .standard)) { error in
            XCTAssertEqual(error as? ModelPreviewPayloadError, .limitExceeded)
        }
    }

    func testIndexOutsideMeshIsRejected() {
        var payload = samplePayload()
        payload.meshes[0].indices = [0, 1, 3]
        XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
        XCTAssertThrowsError(try ModelPreviewModel(payload: payload))
    }

    func testNonFiniteValuesAreRejected() {
        for value in [Float.nan, .infinity, -.infinity] {
            var payload = samplePayload()
            payload.meshes[1].positions[4] = value
            XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
            payload = samplePayload()
            payload.meshes[0].normals[0] = value
            XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
            payload = samplePayload()
            payload.materials[0].roughness = value
            XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
        }
    }

    func testReferencesAreChecked() {
        var payload = samplePayload()
        payload.meshes[0].material = 2
        XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
        payload = samplePayload()
        payload.meshes[0].material = -2
        XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
        payload = samplePayload()
        payload.materials[1].texture = 1
        XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
    }

    func testTextureSizeMustMatchPixels() {
        var payload = samplePayload()
        payload.textures[0].pixels.removeLast()
        XCTAssertThrowsError(try ModelPreviewModel(payload: payload))
        payload = samplePayload()
        payload.textures[0].width = 2048
        XCTAssertThrowsError(try ModelPreviewModel(payload: payload))
    }

    func testCountsMustMatchVertexCount() {
        var payload = samplePayload()
        payload.meshes[0].texcoords.removeLast()
        XCTAssertThrowsError(try ModelPreviewModel(payload: payload))
        payload = samplePayload()
        payload.meshes[0].positions.removeLast()
        XCTAssertThrowsError(try ModelPreviewModel(payload: payload))
    }

    func testMutationFuzzNeverCrashes() throws {
        let base = samplePayload().encoded()
        var generator = SystemRandomNumberGenerator()
        let extremes: [UInt32] = [0, 1, 2, 3, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0xffff_fffe, 0x7f80_0000, 0x7fc0_0000]
        var accepted = 0
        for _ in 0 ..< 20_000 {
            var data = base
            for _ in 0 ..< Int.random(in: 1 ... 4, using: &generator) {
                let offset = Int.random(in: 0 ..< data.count - 4, using: &generator)
                switch Int.random(in: 0 ..< 3, using: &generator) {
                case 0:
                    data[offset] ^= UInt8(1 << Int.random(in: 0 ..< 8, using: &generator))
                case 1:
                    data = patched(data, at: offset, value: extremes.randomElement(using: &generator)!)
                default:
                    data[offset] = UInt8.random(in: 0 ... 255, using: &generator)
                }
            }
            if let payload = try? ModelPreviewPayload.decode(data, limits: .standard) {
                accepted += 1
                XCTAssertNoThrow(try payload.validate(limits: .standard))
                XCTAssertNoThrow(try ModelPreviewModel(payload: payload))
            }
        }
        XCTAssertGreaterThan(accepted, 0)
    }

    func testHalfFloats() {
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0x3c00), 1)
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0xc000), -2)
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0x7bff), 65504)
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0x0001), 5.9604645e-8, accuracy: 1e-12)
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0x0000), 0)
        XCTAssertEqual(ModelPreviewExtractor.halfToFloat(0x7c00), .infinity)
        XCTAssertTrue(ModelPreviewExtractor.halfToFloat(0x7e00).isNaN)
    }

    private func triangleGeometry(_ element: SCNGeometryElement, vertices: [SCNVector3]) -> SCNGeometry {
        return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [element])
    }

    func testMirroredNodeKeepsFrontFaces() throws {
        let element = SCNGeometryElement(indices: [UInt32(0), 1, 2], primitiveType: .triangles)
        let geometry = triangleGeometry(element, vertices: [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(0, 1, 0)])
        for scale: CGFloat in [1, -1] {
            let root = SCNNode()
            let node = SCNNode(geometry: geometry)
            node.scale = SCNVector3(scale, 1, 1)
            root.addChildNode(node)
            let payload = try ModelPreviewExtractor.extract(root, limits: .standard)
            let mesh = payload.meshes[0]
            let point = { (i: Int) -> SIMD3<Float> in
                let index = Int(mesh.indices[i])
                return SIMD3(mesh.positions[index * 3], mesh.positions[index * 3 + 1], mesh.positions[index * 3 + 2])
            }
            let normal = simd_cross(point(1) - point(0), point(2) - point(0))
            XCTAssertGreaterThan(normal.z, 0, "scale \(scale)")
        }
    }

    func testPolygonAndStripElements() throws {
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(1, 1, 0), SCNVector3(0, 1, 0), SCNVector3(0.5, 2, 0)]
        let polygonData = [UInt32(5), 0, 1, 2, 4, 3].withUnsafeBufferPointer { Data(buffer: $0) }
        let polygon = SCNGeometryElement(data: polygonData, primitiveType: .polygon, primitiveCount: 1, bytesPerIndex: 4)
        let strip = SCNGeometryElement(indices: [UInt16(0), 1, 3, 2, 4], primitiveType: .triangleStrip)
        let lines = SCNGeometryElement(indices: [UInt16(0), 1], primitiveType: .line)
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [polygon, strip, lines])))
        let payload = try ModelPreviewExtractor.extract(root, limits: .standard)
        XCTAssertEqual(payload.meshes.count, 2)
        XCTAssertEqual(payload.meshes[0].triangleCount, 3)
        XCTAssertEqual(payload.meshes[1].triangleCount, 3)
    }

    func testBrokenElementIsSkipped() throws {
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(0, 1, 0)]
        let polygonData = [UInt32(1_000_000), 0, 1, 2].withUnsafeBufferPointer { Data(buffer: $0) }
        let polygon = SCNGeometryElement(data: polygonData, primitiveType: .polygon, primitiveCount: 1, bytesPerIndex: 4)
        let outOfRange = SCNGeometryElement(indices: [UInt32(0), 1, 7], primitiveType: .triangles)
        let good = SCNGeometryElement(indices: [UInt32(0), 1, 2], primitiveType: .triangles)
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)], elements: [polygon, outOfRange, good])))
        let payload = try ModelPreviewExtractor.extract(root, limits: .standard)
        XCTAssertEqual(payload.meshes.count, 1)
        XCTAssertEqual(payload.meshes[0].indices, [0, 1, 2])
    }

    @available(macOS 13.0, *)
    private func extractChannels(_ vertices: [SCNVector3], _ uv: [CGPoint], indices: [UInt32], primitiveType: SCNGeometryPrimitiveType, primitiveCount: Int, interleaved: Bool) throws -> ModelPreviewPayload.Mesh {
        let element = SCNGeometryElement(data: indices.withUnsafeBufferPointer { Data(buffer: $0) }, primitiveType: primitiveType, primitiveCount: primitiveCount, indicesChannelCount: 2, interleavedIndicesChannels: interleaved, bytesPerIndex: 4)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(textureCoordinates: uv)], elements: [element], sourceChannels: [0, 1])
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: geometry))
        let payload = try ModelPreviewExtractor.extract(root, limits: .standard)
        XCTAssertEqual(payload.meshes.count, 1)
        return payload.meshes[0]
    }

    private func assertCorners(_ mesh: ModelPreviewPayload.Mesh, positions: [SCNVector3], uv: [CGPoint], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(mesh.indices.count, positions.count, file: file, line: line)
        XCTAssertEqual(mesh.texcoords.count, mesh.vertexCount * 2, file: file, line: line)
        guard mesh.texcoords.count == mesh.vertexCount * 2 else {
            return
        }
        for corner in 0 ..< min(mesh.indices.count, positions.count) {
            let index = Int(mesh.indices[corner])
            guard index < mesh.vertexCount else {
                return XCTFail("corner \(corner) points past the mesh", file: file, line: line)
            }
            XCTAssertEqual(SIMD3(mesh.positions[index * 3], mesh.positions[index * 3 + 1], mesh.positions[index * 3 + 2]), SIMD3(Float(positions[corner].x), Float(positions[corner].y), Float(positions[corner].z)), "corner \(corner)", file: file, line: line)
            XCTAssertEqual(SIMD2(mesh.texcoords[index * 2], mesh.texcoords[index * 2 + 1]), SIMD2(Float(uv[corner].x), Float(uv[corner].y)), "corner \(corner)", file: file, line: line)
        }
    }

    func testTexcoordsOnTheirOwnIndexChannelAreKept() throws {
        guard #available(macOS 13.0, *) else {
            throw XCTSkip("index channels need macOS 13")
        }
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(1, 1, 0), SCNVector3(0, 1, 0)]
        let uv = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        let positionIndices: [UInt32] = [0, 1, 2, 0, 2, 3]
        let texcoordIndices: [UInt32] = [0, 1, 2, 3, 4, 5]
        for interleaved in [false, true] {
            let indices = interleaved ? zip(positionIndices, texcoordIndices).flatMap { [$0, $1] } : positionIndices + texcoordIndices
            let mesh = try extractChannels(vertices, uv, indices: indices, primitiveType: .triangles, primitiveCount: 2, interleaved: interleaved)
            XCTAssertEqual(mesh.triangleCount, 2)
            XCTAssertEqual(mesh.vertexCount, 5, "the seam at the first corner splits it, the equal UVs at the third corner merge")
            assertCorners(mesh, positions: positionIndices.map { vertices[Int($0)] }, uv: texcoordIndices.map { uv[Int($0)] })
        }
    }

    func testPolygonsWithIndexChannelsAreTriangulatedPerChannel() throws {
        guard #available(macOS 13.0, *) else {
            throw XCTSkip("index channels need macOS 13")
        }
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(1, 1, 0), SCNVector3(0, 1, 0)]
        let uv = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.75), CGPoint(x: 0, y: 1)]
        let positionIndices: [UInt32] = [0, 1, 2, 3]
        let texcoordIndices: [UInt32] = [0, 1, 2, 5]
        for interleaved in [false, true] {
            let indices = [UInt32(4)] + (interleaved ? zip(positionIndices, texcoordIndices).flatMap { [$0, $1] } : positionIndices + texcoordIndices)
            let mesh = try extractChannels(vertices, uv, indices: indices, primitiveType: .polygon, primitiveCount: 1, interleaved: interleaved)
            XCTAssertEqual(mesh.triangleCount, 2)
            XCTAssertEqual(mesh.vertexCount, 4)
            let fan = [0, 1, 2, 0, 2, 3]
            assertCorners(mesh, positions: fan.map { vertices[Int(positionIndices[$0])] }, uv: fan.map { uv[Int(texcoordIndices[$0])] })
        }
    }

    func testTexcoordChannelOutOfRangeDropsOnlyTheUVs() throws {
        guard #available(macOS 13.0, *) else {
            throw XCTSkip("index channels need macOS 13")
        }
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(0, 1, 0)]
        let mesh = try extractChannels(vertices, [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)], indices: [0, 1, 2, 0, 1, 9], primitiveType: .triangles, primitiveCount: 1, interleaved: false)
        XCTAssertEqual(mesh.triangleCount, 1)
        XCTAssertEqual(mesh.texcoords, [])
    }

    func testFaceVaryingUsdTexcoordsSurviveImport() throws {
        let usda = """
        #usda 1.0
        (
            upAxis = "Y"
        )
        def Mesh "Quad" {
            uniform token subdivisionScheme = "none"
            point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
            int[] faceVertexCounts = [3, 3]
            int[] faceVertexIndices = [0, 1, 2, 0, 2, 3]
            texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0.5, 0), (1, 1), (0, 1)] (interpolation = "faceVarying")
        }
        """
        let url = directory.appendingPathComponent("face-varying.usda")
        try usda.write(to: url, atomically: true, encoding: .utf8)
        let payload = try ModelPreviewImporter.importPayload(url: url, limits: .standard)
        XCTAssertEqual(payload.meshes.reduce(0) { $0 + $1.triangleCount }, 2)
        for mesh in payload.meshes {
            XCTAssertEqual(mesh.texcoords.count, mesh.vertexCount * 2)
        }
        let texcoords = Set(payload.meshes.flatMap { mesh in stride(from: 0, to: mesh.texcoords.count, by: 2).map { "\(mesh.texcoords[$0]),\(mesh.texcoords[$0 + 1])" } })
        XCTAssertTrue(texcoords.contains("0.5,0.0") || texcoords.contains("0.5,1.0"), "\(texcoords)")
    }

    func testTooComplexModelIsRefused() {
        var limits = ModelPreviewLimits.standard
        limits.maxTriangles = 4
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: SCNSphere(radius: 1)))
        XCTAssertThrowsError(try ModelPreviewExtractor.extract(root, limits: limits)) { error in
            guard case ModelPreviewImportError.tooComplex = error else {
                return XCTFail("\(error)")
            }
        }
    }

    func testTexturedUsdzTravelsAsRawPixels() throws {
        let size = 16
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: size / 2, width: size, height: size / 2))
        let pngURL = directory.appendingPathComponent("top-red.png")
        let destination = CGImageDestinationCreateWithURL(pngURL as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let scene = SCNScene()
        let box = SCNBox(width: 1, height: 2, length: 3, chamferRadius: 0)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = pngURL
        box.materials = [material]
        scene.rootNode.addChildNode(SCNNode(geometry: box))
        let usdz = directory.appendingPathComponent("textured.usdz")
        XCTAssertTrue(scene.write(to: usdz, options: nil, delegate: nil, progressHandler: nil))
        try FileManager.default.removeItem(at: pngURL)

        let payload = try ModelPreviewPayload.decode(ModelPreviewImporter.importPayload(url: usdz, limits: .standard).encoded(), limits: .standard)
        XCTAssertEqual(payload.textures.count, 1)
        let texture = payload.textures[0]
        XCTAssertEqual(texture.width, size)
        XCTAssertEqual(texture.height, size)
        let top = Array(texture.pixels.prefix(4))
        let bottom = Array(texture.pixels.suffix(4))
        XCTAssertTrue(top[0] > 200 && top[2] < 60 && top[3] == 255, "\(top)")
        XCTAssertTrue(bottom[2] > 200 && bottom[0] < 60 && bottom[3] == 255, "\(bottom)")
        XCTAssertEqual(payload.materials.first?.lighting, .physicallyBased)
        XCTAssertEqual(payload.materials.first?.texture, 0)
        let model = try ModelPreviewModel(payload: payload)
        XCTAssertEqual(model.statistics.dimensions.y, 2, accuracy: 0.001)
    }

    func testOutsideTextureIsReadOnlyWithoutSandbox() throws {
        let image = directory.appendingPathComponent("outside.png")
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(TextureStore.image(from: image, maxDimension: 64)?.width, 4)
    }

    func testSandboxProbeSeesThisProcessIsNotSandboxed() {
        XCTAssertFalse(ModelPreviewSandbox.isSandboxed)
        XCTAssertTrue(ModelPreviewSandbox.canListUserHome)
    }

    func testServiceRefusesToParseOutsideSandbox() throws {
        let url = directory.appendingPathComponent("cube.obj")
        try "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".write(to: url, atomically: true, encoding: .utf8)
        let service = ModelPreviewImportService(timeout: 5)
        let done = expectation(description: "reply")
        service.importModel(try FileHandle(forReadingFrom: url), fileExtension: "obj") { data, error in
            XCTAssertNil(data)
            XCTAssertEqual(error, "notSandboxed")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testRemoteWithoutServiceIsUnavailable() {
        let remote = ModelPreviewRemote(serviceName: nil)
        XCTAssertFalse(remote.isAvailable)
        let done = expectation(description: "reply")
        remote.importModel(path: "/dev/null", fileExtension: "obj") { result in
            XCTAssertEqual(result.failureValue, .unavailable)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        XCTAssertNil(ModelPreviewRemote.embeddedServiceName(in: Bundle(for: ModelPreviewPayloadTests.self)))
    }
}

private extension Result {
    var failureValue: Failure? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }
}
