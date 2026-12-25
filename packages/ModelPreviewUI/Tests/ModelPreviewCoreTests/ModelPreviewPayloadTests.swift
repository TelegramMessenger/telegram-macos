import XCTest
import ImageIO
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
        data.replaceSubrange(offset ..< offset + 4, with: littleEndianBytes(value))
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

    func testTexturedUsdTravelsAsRawPixels() throws {
        let size = 16
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: size / 2, width: size, height: size / 2))
        let destination = CGImageDestinationCreateWithURL(directory.appendingPathComponent("top-red.png") as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let usda = """
        #usda 1.0
        def Mesh "Quad" {
            point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 2, 0), (0, 2, 0)]
            int[] faceVertexCounts = [4]
            int[] faceVertexIndices = [0, 1, 2, 3]
            texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = "vertex")
            rel material:binding = </Painted>
        }
        def Material "Painted" {
            token outputs:surface.connect = </Painted/Surface.outputs:surface>
            def Shader "Surface" {
                uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor.connect = </Painted/Picture.outputs:rgb>
                token outputs:surface
            }
            def Shader "Picture" {
                uniform token info:id = "UsdUVTexture"
                asset inputs:file = @top-red.png@
                float3 outputs:rgb
            }
        }
        """
        let url = directory.appendingPathComponent("textured.usda")
        try usda.write(to: url, atomically: true, encoding: .utf8)
        let payload = try ModelPreviewPayload.decode(ModelPreviewImporter.importPayload(url: url, limits: .standard).encoded(), limits: .standard)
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
        XCTAssertEqual(try ModelPreviewModel(payload: payload).statistics.dimensions.y, 2, accuracy: 0.001)
    }

    func testTooComplexModelIsRefused() throws {
        var limits = ModelPreviewLimits.standard
        limits.maxTriangles = 1
        let url = directory.appendingPathComponent("quad.obj")
        try "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ModelPreviewImporter.importPayload(url: url, limits: limits)) { error in
            guard case ModelPreviewImportError.tooComplex = error else {
                return XCTFail("\(error)")
            }
        }
    }

    func testRemoteWithoutServiceIsUnavailable() {
        let remote = ModelPreviewRemote()
        XCTAssertFalse(remote.isAvailable)
        let done = expectation(description: "reply")
        remote.importModel(path: "/dev/null", fileExtension: "obj") { result in
            XCTAssertEqual(result.failureValue, .unavailable)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
        XCTAssertFalse(ModelPreviewRemote.isEmbedded(in: Bundle(for: ModelPreviewPayloadTests.self)))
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
