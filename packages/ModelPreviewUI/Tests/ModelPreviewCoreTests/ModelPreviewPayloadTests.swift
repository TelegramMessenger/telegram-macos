import BoundedInflate
import XCTest
import ImageIO
@testable import ModelPreviewCore
@testable import ModelPreviewImport
import ModelPreviewReaders

final class ModelPreviewPayloadTests: XCTestCase {
    func testTexturedUsdTravelsAsRawPixels() throws {
        let size = 16
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: size / 2, width: size, height: size / 2))
        let image = NSMutableData()
        let destination = CGImageDestinationCreateWithData(image, "public.png" as CFString, 1, nil)!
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
        let archive = try BoundedZip.store([("textured.usda", Data(usda.utf8)), ("top-red.png", image as Data)])
        let payload = try ModelPreviewImportService.payload(from: archive, format: "usdz", limits: .standard)
        func word(_ offset: Int) -> Int { payload[offset ..< offset + 4].reversed().reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual([word(4), word(8), word(12), word(56), word(60)], [1, 1, 1, size, size])
        let pixels = payload[64 ..< 64 + size * size * 4]
        let top = Array(pixels.prefix(4))
        let bottom = Array(pixels.suffix(4))
        XCTAssertTrue(top[0] > 200 && top[2] < 60 && top[3] == 255, "\(top)")
        XCTAssertTrue(bottom[2] > 200 && bottom[0] < 60 && bottom[3] == 255, "\(bottom)")
        XCTAssertEqual([word(44), word(48)], [0, 1])
        XCTAssertEqual(try ModelPreviewModel(data: payload).statistics.dimensions.y, 2, accuracy: 0.001)
    }

    func testTooComplexModelIsRefused() throws {
        var limits = ModelPreviewLimits.standard
        limits.maxTriangles = 1
        let quad = Data("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n".utf8)
        XCTAssertThrowsError(try ModelPreviewImportService.payload(from: quad, format: "obj", limits: limits)) {
            XCTAssertEqual($0 as? ModelReaderError, .tooComplex)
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
        XCTAssertEqual(ModelPreviewRemote.isEmbedded(in: Bundle(for: ModelPreviewPayloadTests.self)), false)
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
