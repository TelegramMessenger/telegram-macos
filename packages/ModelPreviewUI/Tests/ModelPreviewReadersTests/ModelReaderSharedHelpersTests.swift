import Foundation
import LoomModelPayload
import XCTest
@testable import ModelPreviewReaders

final class ModelReaderSharedHelpersTests: XCTestCase {
    func testMathColorMeshAndLayerHelpers() throws {
        XCTAssertEqual(ModelMath.cross(SIMD3(1, 0, 0), SIMD3(0, 1, 0)), SIMD3(0, 0, 1))
        XCTAssertEqual(ModelMath.dot(SIMD3(1, 2, 3), SIMD3(4, -5, 6)), 12)
        let q = ModelMath.realFirstQuaternion(0, 0, 2, 0)
        XCTAssertEqual(q.y, 1, accuracy: 1e-6)
        XCTAssertEqual(q.w, 0, accuracy: 1e-6)
        XCTAssertTrue(SIMD3<Float>(1, -2, 3).isFinite)
        XCTAssertFalse(SIMD3<Float>(1, .nan, 3).isFinite)
        XCTAssertFalse(SIMD3<Float>(1, 2, .infinity).isFinite)
        var buffer: [Float] = []
        buffer.append(SIMD3<Float>(1, 2, 3))
        XCTAssertEqual(buffer, [1, 2, 3])

        XCTAssertEqual(ModelColor.clamped(-0.5), 0)
        XCTAssertEqual(ModelColor.clamped(0.25), 0.25)
        XCTAssertEqual(ModelColor.clamped(2.0), 1)
        XCTAssertEqual(ModelColor.clamped(.nan, fallback: 0.5), 0.5)
        XCTAssertEqual(ModelColor.clamped(.infinity, fallback: 0), 0)

        var source = ModelMeshSource(positions: [0, 0, 0], texcoords: [0.25, 0.2, 0.75, 0.8])
        source.flipTexcoordsV()
        XCTAssertEqual(source.texcoords[0], 0.25, accuracy: 1e-6)
        XCTAssertEqual(source.texcoords[1], 0.8, accuracy: 1e-6)
        XCTAssertEqual(source.texcoords[2], 0.75, accuracy: 1e-6)
        XCTAssertEqual(source.texcoords[3], 0.2, accuracy: 1e-6)

        XCTAssertEqual(USDLayer.joinPath("/", "Root"), "/Root")
        XCTAssertEqual(USDLayer.joinPath("/Root", "Mesh"), "/Root/Mesh")
        var layer = USDLayer()
        let root = try layer.child(of: 0, named: "Root", limit: 8)
        let first = try layer.variant(of: root, set: "lod", name: "high", limit: 8)
        XCTAssertEqual(try layer.variant(of: root, set: "lod", name: "high", limit: 8), first)
        XCTAssertNotEqual(try layer.variant(of: root, set: "lod", name: "low", limit: 8), first)

        var property = USDProperty()
        property.applyMetadata("interpolation", .string("faceVarying"))
        property.applyMetadata("elementSize", .number(4))
        property.applyMetadata("bindMaterialAs", .string("strongerThanDescendants"))
        XCTAssertEqual(property.interpolation, "faceVarying")
        XCTAssertEqual(property.elementSize, 4)
        XCTAssertTrue(property.overridesDescendants)
        property.applyMetadata("elementSize", .number(0))
        property.applyMetadata("elementSize", .number(4097))
        XCTAssertEqual(property.elementSize, 4)
        property.applyMetadata("bindMaterialAs", .string("weakerThanDescendants"))
        XCTAssertFalse(property.overridesDescendants)
    }

    func testUSDADelimitedSequencesDictionariesAndPLYPropertySkipping() throws {
        let usda = "#usda 1.0\n(\n customLayerData = { string label = \"hi\\tthere\"\n int[] counts = [1, 2]\n dictionary nested = { token mode: \"fast\" } }\n)\n"
            + "def Mesh \"Box\" (variants = { string look = \"a\" }) {\n"
            + " point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n"
            + " int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n"
            + " variantSet \"look\" = { \"a\" { bool doubleSided = true } }\n}\n"
        let usdPayload = try ModelReader.payload(from: Data(usda.utf8), format: "usda")
        XCTAssertEqual(usdPayload.meshes.count, 1)
        XCTAssertEqual(usdPayload.materials.first?.isDoubleSided, true)

        let ply = "ply\nformat ascii 1.0\nelement vertex 3\nproperty list uchar int tags\nproperty float x\nproperty float y\nproperty float z\n"
            + "element face 1\nproperty float ignored_scalar\nproperty list uchar int extra_list\nproperty list uchar int vertex_indices\n"
            + "element trailing 1\nproperty list uchar int trailing_list\nproperty float trailing_scalar\nend_header\n"
            + "2 9 8 0 0 0\n1 7 1 0 0\n0 0 1 0\n1.5 2 4 5 3 0 1 2\n1 3 9.0\n"
        let plyPayload = try ModelReader.payload(from: Data(ply.utf8), format: "ply")
        XCTAssertEqual(plyPayload.meshes.count, 1)
        XCTAssertEqual(plyPayload.meshes[0].triangleCount, 1)
    }
}
