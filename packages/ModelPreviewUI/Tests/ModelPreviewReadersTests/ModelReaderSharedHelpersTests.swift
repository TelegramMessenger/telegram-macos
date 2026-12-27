import Foundation
import LoomModelPayload
import XCTest
@testable import ModelPreviewReaders

final class ModelReaderSharedHelpersTests: XCTestCase {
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
