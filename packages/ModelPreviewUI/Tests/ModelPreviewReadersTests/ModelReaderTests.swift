import BoundedInflate
import Foundation
import XCTest
import LoomGLTF
import LoomModelPayload
@testable import ModelPreviewReaders

final class ModelReaderTests: XCTestCase {
    private let quad = """
    #usda 1.0
    def Mesh "Quad" {
        point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
        int[] faceVertexCounts = [4]
        int[] faceVertexIndices = [0, 1, 2, 3]
        texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (interpolation = "vertex")
    }
    """

    private func read(_ text: String, _ format: String, limits: ModelPreviewLimits = .standard) throws -> ModelPreviewPayload {
        try ModelReader.payload(from: Data(text.utf8), format: format, limits: limits)
    }

    func testTextFormatsReadTheSameQuad() throws {
        let sources = [
            "usda": quad,
            "obj": "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n",
            "ply": "ply\nformat ascii 1.0\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n1 1 0\n0 1 0\n4 0 1 2 3\n",
            "stl": "solid q\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 1 1 0\nendloop\nendfacet\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 1 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid q\n",
        ]
        for (format, source) in sources {
            let payload = try read(source, format)
            XCTAssertEqual(payload.meshes.reduce(0) { $0 + $1.triangleCount }, 2, format)
            let positions = payload.meshes.flatMap(\.positions)
            XCTAssertEqual(positions.max(), 1, format)
            XCTAssertEqual(positions.min(), 0, format)
            XCTAssertEqual(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard), payload, format)
        }
    }

    func testTextureRowsStartAtTheTop() throws {
        let mesh = try read(quad, "usda").meshes[0]
        XCTAssertEqual(mesh.texcoords, [0, 1, 1, 1, 1, 0, 0, 0])
    }

    func testMissingObjTexcoordsDoNotDropTheOthers() throws {
        let mesh = try read("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 1 0\nf 1/1 2/1 3/1\nf 1 3 4\n", "obj").meshes[0]
        XCTAssertEqual(mesh.texcoords.count, mesh.vertexCount * 2)
    }

    func testRoughnessWrittenByModelIOIsRead() throws {
        var resources = ModelReaderResources()
        resources.file = { _, _ in Data("newmtl a\nroughness 0.5 0.5 0.5\n".utf8) }
        let data = Data("mtllib a.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl a\nf 1 2 3\n".utf8)
        XCTAssertEqual(try ModelReader.payload(from: data, format: "obj", resources: resources).materials.map(\.roughness), [0.5])
    }

    func testFixturesFromTheTestBundleAreRead() throws {
        for (name, data) in try fixtures() {
            XCTAssertNoThrow(try ModelReader.payload(from: data, format: (name as NSString).pathExtension).validate(limits: .standard), name)
        }
    }

    func testSmallGlbIsReadWithoutADisplay() throws {
        let positions: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0]
        var binary = Data()
        for value in positions {
            binary.append(contentsOf: littleEndian(value.bitPattern))
        }
        var json = Data(#"{"asset":{"version":"2.0"},"buffers":[{"byteLength":36}],"bufferViews":[{"buffer":0,"byteLength":36}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}],"scene":0}"#.utf8)
        while json.count % 4 != 0 {
            json.append(0x20)
        }
        var glb = Data()
        for word in [0x4654_6c67, 2, UInt32(28 + json.count + binary.count), UInt32(json.count), 0x4e4f_534a] as [UInt32] {
            glb.append(contentsOf: littleEndian(word))
        }
        glb.append(json)
        glb.append(contentsOf: littleEndian(UInt32(binary.count)))
        glb.append(contentsOf: littleEndian(0x004e_4942))
        glb.append(binary)
        let payload = try GLTFImporter.payload(from: glb, options: GLTFImportOptions(limits: .untrusted))
        try payload.validate(limits: .untrusted)
        XCTAssertEqual(payload.meshes.map(\.triangleCount), [1])
        XCTAssertEqual(payload.meshes[0].positions, positions)
    }

    private func area(_ mesh: ModelPreviewPayload.Mesh) -> Float {
        func point(_ corner: Int) -> SIMD2<Float> {
            let at = Int(mesh.indices[corner]) * 3
            return SIMD2(mesh.positions[at], mesh.positions[at + 1])
        }
        return stride(from: 0, to: mesh.indices.count, by: 3).reduce(0) { sum, first in
            let a = point(first + 1) - point(first), b = point(first + 2) - point(first)
            XCTAssertGreaterThan(a.x * b.y - a.y * b.x, 0, "triangle \(first / 3)")
            return sum + (a.x * b.y - a.y * b.x) / 2
        }
    }

    private func corners(_ mesh: ModelPreviewPayload.Mesh) -> [[Float]] {
        mesh.indices.map { index in
            let at = Int(index)
            return [mesh.positions[at * 3], mesh.positions[at * 3 + 1], mesh.texcoords[at * 2], 1 - mesh.texcoords[at * 2 + 1]]
        }
    }

    func testMirroredTransformKeepsFrontFaces() throws {
        for scale in [1, -1] {
            let mesh = try read("""
            #usda 1.0
            def Mesh "Triangle" {
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                float3 xformOp:scale = (\(scale), 1, 1)
                uniform token[] xformOpOrder = ["xformOp:scale"]
            }
            """, "usda").meshes[0]
            XCTAssertEqual(area(mesh), 0.5, accuracy: 1e-6)
        }
    }

    func testPolygonsAndStripsAreTriangulated() throws {
        let vertices = "0 0 0\n1 0 0\n1 1 0\n0 1 0\n0.5 2 0\n"
        let header = "ply\nformat ascii 1.0\nelement vertex 5\nproperty float x\nproperty float y\nproperty float z\n"
        let sources = [
            ("obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nv 0.5 2 0\nl 1 2\nf 1 2 3 5 4\n"),
            ("ply", header + "element face 1\nproperty list uchar int vertex_indices\nelement edge 1\nproperty int vertex1\nproperty int vertex2\nend_header\n" + vertices + "5 0 1 2 4 3\n0 1\n"),
            ("ply", header + "element tristrips 1\nproperty list int int vertex_indices\nend_header\n" + vertices + "5 0 1 3 2 4\n"),
        ]
        for (format, source) in sources {
            let payload = try read(source, format)
            XCTAssertEqual(payload.meshes.map(\.triangleCount), [3], source)
            XCTAssertEqual(area(payload.meshes[0]), 1.5, accuracy: 1e-6, source)
        }
    }

    func testSublayersAndNestedReferencesAreComposed() throws {
        let layers = [
            "geometry/body.usda": "#usda 1.0\n(\n subLayers = [@./parts/shape.usda@]\n)\ndef Xform \"World\" { def \"Copy\" (references = @parts/wheel.usda@</Wheel>) {} }\n",
            "geometry/parts/shape.usda": "#usda 1.0\n" + mesh("World/Body", height: 1),
            "geometry/parts/wheel.usda": "#usda 1.0\ndef \"Wheel\" (references = @../tire.usda@</Tire>) {}\n",
            "geometry/tire.usda": "#usda 1.0\n" + mesh("Tire", height: 3),
        ]
        var opened: [String] = []
        let resources = ModelReaderResources(file: { path, _ in
            opened.append(path)
            return layers[path].map { Data($0.utf8) }
        })
        let root = "#usda 1.0\n(\n subLayers = [\n @geometry/body.usda@ (offset = 1),\n @missing.usda@\n ]\n)\nover \"World\" { over \"Body\" { double3 xformOp:translate = (5, 0, 0)\n uniform token[] xformOpOrder = [\"xformOp:translate\"] } }\n"
        let payload = try ModelReader.payload(from: Data(root.utf8), format: "usda", resources: resources)
        XCTAssertEqual(payload.meshes.map(\.positions), [[5, 0, 0, 6, 0, 0, 5, 1, 0], [0, 0, 0, 1, 0, 0, 0, 3, 0]])
        XCTAssertEqual(opened.sorted(), (layers.keys + ["missing.usda"]).sorted())
    }

    func testSublayersThatIncludeEachOtherEnd() throws {
        let resources = ModelReaderResources(file: { path, _ in
            Data(("#usda 1.0\n(\n subLayers = [@b.usda@, @a.usda@]\n)\n" + self.mesh(path == "a.usda" ? "A" : "B", height: 1)).utf8)
        })
        let payload = try ModelReader.payload(from: Data("#usda 1.0\n(\n subLayers = [@a.usda@]\n)\n".utf8), format: "usda", resources: resources)
        XCTAssertEqual(payload.meshes.count, 2)
    }

    private func mesh(_ path: String, height: Int) -> String {
        let names = path.split(separator: "/")
        let body = "def Mesh \"\(names.last!)\" {\n point3f[] points = [(0, 0, 0), (1, 0, 0), (0, \(height), 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n}\n"
        return names.dropLast().reversed().reduce(body) { "def Xform \"\($1)\" {\n\($0)}\n" }
    }

    func testBrokenFacesAreSkipped() throws {
        let obj = try read("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 8\nf 1 2 3\n", "obj")
        XCTAssertEqual(obj.meshes.map(\.indices), [[0, 1, 2]])
        let usd = try read("""
        #usda 1.0
        def Mesh "Broken" {
            point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
            int[] faceVertexCounts = [1000000]
            int[] faceVertexIndices = [0, 1, 2]
        }
        def Mesh "Good" {
            point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
            int[] faceVertexCounts = [3, 3]
            int[] faceVertexIndices = [0, 1, 7, 0, 1, 2]
        }
        """, "usda")
        XCTAssertEqual(usd.meshes.map(\.indices), [[0, 1, 2]])
    }

    func testTexcoordsWithTheirOwnIndicesAreKept() throws {
        let points = "point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]\nint[] faceVertexCounts = [3, 3]\nint[] faceVertexIndices = [0, 1, 2, 0, 2, 3]\n"
        let sources = [
            ("usda", "#usda 1.0\ndef Mesh \"M\" {\n" + points + "texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0.5, 0), (1, 1), (0, 1)] (interpolation = \"faceVarying\")\n}\n"),
            ("usda", "#usda 1.0\ndef Mesh \"M\" {\n" + points + "texCoord2f[] primvars:st = [(0, 1), (0.5, 0), (1, 1), (1, 0), (0, 0)] (interpolation = \"faceVarying\")\nint[] primvars:st:indices = [4, 3, 2, 1, 2, 0]\n}\n"),
            ("obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0.5 0\nvt 1 1\nvt 0 1\nf 1/1 2/2 3/3\nf 1/4 3/5 4/6\n"),
        ]
        for (format, source) in sources {
            let mesh = try read(source, format).meshes[0]
            XCTAssertEqual(mesh.vertexCount, 5, "the seam at the first corner splits it, the equal UVs at the third corner merge")
            XCTAssertEqual(corners(mesh), [[0, 0, 0, 0], [1, 0, 1, 0], [1, 1, 1, 1], [0, 0, 0.5, 0], [1, 1, 1, 1], [0, 1, 0, 1]], source)
        }
    }

    func testPolygonsKeepTheUVsOfTheirCorners() throws {
        let mesh = try read("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0.25 0.25\nvt 0.75 0.75\nvt 0 1\nf 1/1 2/2 3/3 4/6\n", "obj").meshes[0]
        XCTAssertEqual(mesh.vertexCount, 4)
        XCTAssertEqual(corners(mesh), [[0, 0, 0, 0], [1, 0, 1, 0], [1, 1, 1, 1], [0, 0, 0, 0], [1, 1, 1, 1], [0, 1, 0, 1]])
    }

    func testTexcoordIndexOutOfRangeDropsOnlyTheUVs() throws {
        let sources = [
            ("obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nf 1/1 2/2 3/10\n"),
            ("usda", "#usda 1.0\ndef Mesh \"M\" {\npoint3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\nint[] faceVertexCounts = [3]\nint[] faceVertexIndices = [0, 1, 2]\ntexCoord2f[] primvars:st = [(0, 0), (1, 0)] (interpolation = \"faceVarying\")\nint[] primvars:st:indices = [0, 1, 9]\n}\n"),
        ]
        for (format, source) in sources {
            let mesh = try read(source, format).meshes[0]
            XCTAssertEqual(mesh.triangleCount, 1, format)
            XCTAssertEqual(mesh.texcoords, [], format)
        }
    }

    func testNumbersAreReadLikeSwiftReadsThem() {
        var words = ["0", "-0", "-0.0", "7", "+1.5", ".5", "5.", "1e5", "1E+05", "2.5e-07", "1e-45", "1e+100", "16777217", "9007199254740993", "1.0000000596046448",
                     "1.00000017881393432617", "3.4028236e+38", "00012.50", "0x1p3", "nan", "inf", "1_0", "abc", "-", "1.2.3", "1e", "1e+5x"]
        for index in 1 ..< 400 {
            let value = 1 / Float(index) - 0.3
            words += ["\(value)", String(format: "%.6f", Double(value)), String(format: "%.9e", Double(value) * 1e-9), String(format: "%.17g", Double(value))]
        }
        for word in words {
            let bytes = Array(" \(word) x".utf8)
            var floats = ByteCursor(bytes), doubles = floats
            XCTAssertEqual(floats.float(in: bytes.count)?.bitPattern, Float(word)?.bitPattern, word)
            XCTAssertEqual(doubles.double(in: bytes.count)?.bitPattern, Double(word)?.bitPattern, word)
            XCTAssertEqual(floats.offset, word.utf8.count + 1, word)
            XCTAssertEqual(doubles.offset, word.utf8.count + 1, word)
        }
        for word in ["0", "12", "-7", "+3", "-", "", "1/2", "999999999999999999", "9223372036854775807", "9223372036854775808"] {
            XCTAssertEqual(ByteCursor(Array(word.utf8)).integer(0 ..< word.utf8.count), Int(word), word)
        }
    }

    func testNumbersOfTextUSDAreReadLikeSwiftReadsThem() throws {
        let words = ["0", "-0", "1.5", "-2.25e-3", "1E+05", "0.1", ".5", "5.", "+7", "1e400", "nan", "-inf", "0x1p3", "00012.50", "9007199254740993", "123456789012345678901", "1e-45"]
        func values(_ text: String) throws -> USDValue? {
            try USDAParser.layer(Array("#usda 1.0\ndef \"A\" {\nfloat3[] x = \(text)\n}\n".utf8)).prims[1].properties["x"]?.value
        }
        func check(_ value: USDValue?, _ expected: [String], width: Int, line: UInt = #line) {
            guard case let .numbers(numbers, found)? = value else { return XCTFail("no numbers", line: line) }
            XCTAssertEqual(numbers.map(\.bitPattern), expected.compactMap { Double($0)?.bitPattern }, line: line)
            XCTAssertEqual(found, width, line: line)
        }
        check(try values("[" + words.joined(separator: ", ") + "]"), words, width: 1)
        check(try values("[" + words.map { "(1, \($0) ,-3)" }.joined(separator: ",\n") + ",]"), words.flatMap { ["1", $0, "-3"] }, width: 3)
        check(try values("[(1,2,3,), # one\n(4 /* two */, 5, true)]"), ["1", "2", "3", "4", "5", "1"], width: 3)
        check(try values("(1, 2)"), ["1", "2"], width: 2)
        check(try values("((1, 2), (3, 4))"), ["1", "2", "3", "4"], width: 2)
        check(try values("[(), ()]"), [], width: 1)
        check(try values("[(1, 2), (3, \"a\")]"), ["1", "2"], width: 2)
        XCTAssertEqual(try values("[1, (2, 3), \"a\"]")?.names, ["a"])
        for broken in ["[1, 1:2]", "[(1, 2)", "[(1 2)]", "[(1, 2)) ]"] { XCTAssertThrowsError(try values(broken), broken) }
    }

    func testLinesOfAnyKindAreReadTheSame() throws {
        let plain = try read("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 3//1 4//1\n", "obj")
        for text in ["v 0 0 0\r\nv 1 0 0\r\nv 1 1 0\r\nv 0 1 0\r\nvn 0 0 1\r\nf 1//1 2//1 3//1 4//1",
                     "# a\n  v 0 0 0 # b\nv\t1 0 0#c\rv 1 1 0\n\n\0v 5 5 5\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 \\\n3//1 4//1 # d\n",
                     "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf -4//-1 -3//-1 -2//-1 -1//-1\n"] {
            XCTAssertEqual(try read(text, "obj"), plain, text)
        }
        XCTAssertEqual(plain.meshes[0].vertexCount, 4)
    }

    func testEqualCornersShareOneVertex() throws {
        let side = 40
        var text = "vn 0 0 1\nvn 0 0 1\nvn 0 1 0\n"
        for row in 0 ... side { for column in 0 ... side { text += "v \(column) \(row) 0\n" } }
        for row in 0 ..< side {
            for column in 0 ..< side {
                let first = row * (side + 1) + column + 1, normal = row == 0 ? 3 : 1 + column % 2
                text += "f " + [first, first + 1, first + side + 2, first + side + 1].map { "\($0)//\(normal)" }.joined(separator: " ") + "\n"
            }
        }
        let mesh = try read(text, "obj").meshes[0]
        XCTAssertEqual(mesh.triangleCount, side * side * 2)
        XCTAssertEqual(mesh.vertexCount, (side + 1) * (side + 2))
        XCTAssertEqual(Set(mesh.indices).count, mesh.vertexCount)
    }

    func testTextureOutsideTheModelDirectoryIsNotRead() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ModelReaderTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("model", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        try Data([1]).write(to: directory.appendingPathComponent("outside.png"))
        try Data([2]).write(to: folder.appendingPathComponent("inside.png"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.png"), withDestinationURL: directory.appendingPathComponent("outside.png"))
        let file = ModelReaderResources.files(in: folder)
        XCTAssertEqual(file("inside.png", 16), Data([2]))
        for path in ["../outside.png", "link.png", directory.appendingPathComponent("outside.png").path, "file:///etc/hosts"] {
            XCTAssertNil(file(path, 16), path)
        }
        XCTAssertNil(file("inside.png", 0))
    }

    func testSkeletonWeightsMaterialAndAnimationAreRead() throws {
        let matrices = "[((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1)), ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 1, 0, 1))]"
        let payload = try read("""
        #usda 1.0
        (
            timeCodesPerSecond = 10
        )
        def SkelRoot "Root" {
            def Skeleton "Skel" {
                uniform token[] joints = ["root", "root/child"]
                uniform matrix4d[] bindTransforms = \(matrices)
                uniform matrix4d[] restTransforms = \(matrices)
                rel skel:animationSource = </Root/Skel/wave>
                def SkelAnimation "wave" {
                    uniform token[] joints = ["root", "root/child"]
                    float3[] translations.timeSamples = { 1: [(0, 0, 0), (0, 1, 0)], 6: [(0, 0, 0), (0, 1.5, 0)] }
                    quatf[] rotations.timeSamples = { 1: [(1, 0, 0, 0), (1, 0, 0, 0)], 6: [(1, 0, 0, 0), (0.70710677, 0, 0, 0.70710677)] }
                    half3[] scales = [(1, 1, 1), (1, 1, 1)]
                }
            }
            def Mesh "Body" {
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 2, 0)]
                int[] faceVertexCounts = [3, 3]
                int[] faceVertexIndices = [0, 1, 2, 1, 3, 2]
                normal3f[] normals = [(0, 0, 1), (0, 0, 1), (0, 0, 1), (0, 0, 1)] (interpolation = "vertex")
                texCoord2f[] primvars:st = [(0, 0), (1, 0), (0, 0.5), (0, 1)] (interpolation = "vertex")
                int[] primvars:skel:jointIndices = [0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 1, 0, 1, 0, 0, 0] (elementSize = 4 interpolation = "vertex")
                float[] primvars:skel:jointWeights = [2, 0, 0, 0, 0.3, 0.7, 0, 0, 0.25, 0.25, 0.5, 0, 1, 0, 0, 0] (elementSize = 4 interpolation = "vertex")
                rel skel:skeleton = </Root/Skel>
                rel material:binding = </Root/PBR>
            }
            def Material "PBR" {
                token outputs:surface.connect = </Root/PBR/Surface.outputs:surface>
                def Shader "Surface" {
                    uniform token info:id = "UsdPreviewSurface"
                    color3f inputs:diffuseColor = (0.2, 0.6, 0.9)
                    float inputs:metallic = 0.3
                    float inputs:roughness = 0.4
                    token outputs:surface
                }
            }
        }
        """, "usda")
        XCTAssertEqual(payload.skeleton?.joints.map(\.parentIndex), [-1, 0])
        XCTAssertEqual(payload.skeleton?.joints[1].bindTranslation.y ?? 0, 1, accuracy: 1e-4)
        XCTAssertEqual(payload.animations.map(\.name), ["wave"])
        XCTAssertEqual(payload.animations[0].duration, 0.5, accuracy: 1e-4)
        XCTAssertEqual(payload.animations[0].tracks.map(\.jointIndex), [0, 1])
        XCTAssertEqual(payload.animations[0].tracks[1].translations, [0, 1, 0, 0, 1.5, 0])
        XCTAssertEqual(payload.meshes.count, 1)
        XCTAssertTrue(payload.meshes[0].isSkinned)
        XCTAssertEqual(payload.meshes[0].texcoords.count, 8)
        XCTAssertEqual(payload.meshes[0].jointWeights, [1, 0, 0, 0, 0.3, 0.7, 0, 0, 0.25, 0.75, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(payload.materials.count, 1)
        XCTAssertEqual(payload.materials[0].metalness, 0.3, accuracy: 1e-3)
        XCTAssertEqual(payload.materials[0].roughness, 0.4, accuracy: 1e-3)
    }

    func testMaterialBoundStrongerThanDescendantsWins() throws {
        let material = { (name: String, red: Double) in
            "def Material \"\(name)\" { token outputs:surface.connect = </\(name)/S.outputs:surface>\n def Shader \"S\" { uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor = (\(red), 0, 0)\n token outputs:surface } }\n"
        }
        let quad = "point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]\n int[] faceVertexCounts = [3, 3]\n int[] faceVertexIndices = [0, 1, 2, 0, 2, 3]\n"
        for (strength, expected) in [("strongerThanDescendants", [1.0]), ("weakerThanDescendants", [0.5, 0.25])] {
            let payload = try read("""
            #usda 1.0
            \(material("Whole", 1))\(material("Part", 0.25))\(material("Mesh", 0.5))
            def Material "Broken" { token outputs:surface.connect = </Broken/Missing.outputs:surface> }
            def Xform "Root" {
                rel material:binding = </Whole> ( bindMaterialAs = "\(strength)" )
                def Mesh "M" {
                    \(quad)
                    rel material:binding = </Mesh> ( bindMaterialAs = "weakerThanDescendants" )
                    def GeomSubset "Second" {
                        int[] indices = [0]
                        rel material:binding = </Part>
                    }
                }
            }
            def Mesh "Plain" { \(quad) rel material:binding = </Broken> }
            """, "usda")
            let reds = payload.meshes.map { payload.materials[Int($0.material)] }
            XCTAssertEqual(Set(reds.dropLast().map(\.color.x)).count, expected.count, strength)
            XCTAssertEqual(reds.last?.color, SIMD4(1, 1, 1, 1))
            XCTAssertEqual(reds.last?.lighting, .blinn)
        }
    }

    func testMaterialsShareTheSameTexture() throws {
        var decoded = 0
        let resources = ModelReaderResources(file: { path, _ in path == "a.png" ? Data([1]) : nil }, texture: { _, _ in
            decoded += 1
            return ModelPreviewPayload.Texture(width: 1, height: 1, pixels: Data([1, 2, 3, 255]))
        })
        let part = { (name: String) in
            "def Material \"\(name)\" { token outputs:surface.connect = </\(name)/S.outputs:surface>\n def Shader \"S\" { uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor.connect = </\(name)/T.outputs:rgb>\n token outputs:surface }\n def Shader \"T\" { uniform token info:id = \"UsdUVTexture\"\n asset inputs:file = @./a.png@\n float3 outputs:rgb } }\n" +
                "def Mesh \"Mesh\(name)\" { point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n rel material:binding = </\(name)> }\n"
        }
        let payload = try ModelReader.payload(from: Data(("#usda 1.0\n" + part("A") + part("B")).utf8), format: "usda", resources: resources)
        XCTAssertEqual(payload.materials.map(\.texture), [0, 0])
        XCTAssertEqual(payload.textures.count, 1)
        XCTAssertEqual(decoded, 1)
    }

    func testFiveInfluencesAndTheBindTransformAreRead() throws {
        let names = (0 ..< 5).map { count in (0 ... count).map { "b\($0)" }.joined(separator: "/") }
        let bind = (0 ..< 5).map { "((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, \(Float($0) * 0.5), 0, 1))" }.joined(separator: ", ")
        let rest = (0 ..< 5).map { "((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, \($0 == 0 ? 0 : 0.5), 0, 1))" }.joined(separator: ", ")
        let payload = try read("""
        #usda 1.0
        (
            timeCodesPerSecond = 10
        )
        def SkelRoot "Root" {
            def Skeleton "Skel" {
                uniform token[] joints = [\(names.map { "\"\($0)\"" }.joined(separator: ", "))]
                uniform matrix4d[] bindTransforms = [\(bind)]
                uniform matrix4d[] restTransforms = [\(rest)]
                def SkelAnimation "lift" {
                    uniform token[] joints = ["b0/b1"]
                    float3[] translations.timeSamples = { 0: [(0, 0.5, 0)], 4: [(0, 1, 0)] }
                }
            }
            def Mesh "Body" {
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                matrix4d primvars:skel:geomBindTransform = ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (2, 0, 0, 1))
                int[] primvars:skel:jointIndices = [0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 0, 1, 2, 3, 4] (elementSize = 5 interpolation = "vertex")
                float[] primvars:skel:jointWeights = [0.05, 0.4, 0.25, 0.2, 0.1, 0.05, 0.4, 0.25, 0.2, 0.1, 0.05, 0.4, 0.25, 0.2, 0.1] (elementSize = 5 interpolation = "vertex")
                rel skel:skeleton = </Root/Skel>
            }
        }
        """, "usda")
        XCTAssertEqual(payload.skeleton?.joints.count, 5)
        XCTAssertEqual(payload.meshes[0].positions[0], 2, accuracy: 1e-4)
        XCTAssertEqual(Array(payload.meshes[0].jointIndices.prefix(4)), [1, 2, 3, 4])
        XCTAssertEqual(payload.meshes[0].jointWeights.prefix(4).reduce(0, +), 1, accuracy: 1e-4)
        XCTAssertEqual(payload.animations.count, 1)
        XCTAssertEqual(payload.animations[0].duration, 0.4, accuracy: 1e-4)
        XCTAssertEqual(payload.animations[0].tracks.map(\.jointIndex), [1])
    }

    func testClipNamesStripPathsAndReserveSpaceForCollisionSuffixes() throws {
        var used = Set<String>()
        XCTAssertEqual(try ModelNames.unique("/private/models/longname_2", used: &used, maxBytes: 10), "longname_2")
        XCTAssertEqual(try ModelNames.unique("private\\longname_2", used: &used, maxBytes: 10), "longname_3")
        XCTAssertEqual(try ModelNames.unique("WALK", used: &used, maxBytes: 10), "WALK")
    }

    func testSkinInfluencesDropTheWeakestAndNormalize() {
        let (indices, weights) = ModelSkinWeights.normalize([(0, 0.1), (1, 0.5), (2, 0.2), (3, 0.4), (4, 0.3), (1, 0.1)])
        XCTAssertEqual(indices, [1, 3, 4, 2])
        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 1e-5)
        XCTAssertEqual(weights[0], 0.6 / 1.5, accuracy: 1e-5)
    }

    func testHalfFloats() {
        XCTAssertEqual(USDCReader.half(0x3c00), 1)
        XCTAssertEqual(USDCReader.half(0xc000), -2)
        XCTAssertEqual(USDCReader.half(0x7bff), 65504)
        XCTAssertEqual(USDCReader.half(0x0001), 5.9604645e-8, accuracy: 1e-12)
        XCTAssertEqual(USDCReader.half(0x0000), 0)
        XCTAssertEqual(USDCReader.half(0x7c00), .infinity)
        XCTAssertTrue(USDCReader.half(0x7e00).isNaN)
    }

    func testLimitsAreEnforced() {
        var limits = ModelPreviewLimits.standard
        limits.maxTriangles = 1
        XCTAssertThrowsError(try read(quad, "usda", limits: limits)) { XCTAssertEqual($0 as? ModelReaderError, .tooComplex) }
        limits = .standard
        limits.maxFileSize = 8
        XCTAssertThrowsError(try read(quad, "usda", limits: limits)) { XCTAssertEqual($0 as? ModelReaderError, .tooLarge) }
        XCTAssertThrowsError(try read("", "obj")) { XCTAssertEqual($0 as? ModelReaderError, .emptyModel) }
        XCTAssertThrowsError(try read("x", "fbx")) { XCTAssertEqual($0 as? ModelReaderError, .unsupportedFormat) }
    }

    func testHostileInputsEndInAnError() {
        let ply = "ply\nformat ascii 1.0\n"
        let position = "property float x\nproperty float y\nproperty float z\n"
        let cases: [(String, String)] = [
            ("obj", "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 4000000000\n"),
            ("obj", "v nan 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"),
            ("obj", "v 0 0 0\nf -9 -9 -9\n"),
            ("ply", ply + "element vertex 4000000000\n" + position + "end_header\n"),
            ("ply", ply + "element vertex 3\n" + position + "element face 4000000000\nproperty list uint int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n4000000000 0\n"),
            ("usda", "#usda 1.0\n" + String(repeating: "def Xform \"a\" {\n", count: 4000)),
            ("usda", "#usda 1.0\ndef Mesh \"M\" { point3f[] points = " + String(repeating: "[", count: 100_000)),
            ("usda", "#usda 1.0\ndef \"A\" (references = </B>) {}\ndef \"B\" (references = </A>) {}\n"),
            ("usda", "#usda 1.0\ndef \"A\" { def \"B\" (references = </A>) {} }\n"),
            ("usda", "#usda 1.0\ndef Mesh \"M\" { point3f[] points = [(0, 0, 0)]\n int[] faceVertexCounts = [2000000000]\n int[] faceVertexIndices = [0] }\n"),
            ("usda", bomb()),
        ]
        for (format, source) in cases {
            XCTAssertThrowsError(try read(source, format), String(source.prefix(120)))
        }
    }

    func testListsThatWouldTakeTooLongEndInAnError() throws {
        func repeated(_ count: Int, _ line: (Int) -> String) -> String { (0 ..< count).map(line).joined() }
        let copies = repeated(4000) { "def \"B\($0)\" (references = </A>) {}\n" }
        let points = repeated(60_000) { _ in "(0, 0, 0)," }
        var lookups = 0
        let resources = ModelReaderResources(file: { _, _ in
            lookups += 1
            return nil
        })
        for (name, source) in [
            ("missing files", "def \"A\" (references = [" + repeated(20_000) { "@m\($0).usda@," } + "]) {}\n" + copies),
            ("shared points", "class Mesh \"A\" { point3f[] points = [" + points + "] }\n" + copies),
            ("growing targets", "def \"A\" {\n" + repeated(20_000) { _ in "add rel x = </B>\n" } + "}\n"),
        ] {
            XCTAssertThrowsError(try ModelReader.payload(from: Data(("#usda 1.0\n" + source).utf8), format: "usda", resources: resources), name) {
                XCTAssertEqual($0 as? ModelReaderError, .tooComplex, name)
            }
        }
        XCTAssertLessThan(lookups, 5000)
    }

    func testReferencesUnderNamesOfAnyScriptKeepTheirMaterials() throws {
        let source = """
        #usda 1.0
        def Xform "Ваза" {
            def Material "Glas" { token outputs:surface.connect = </Ваза/Glas/S.outputs:surface>
                def Shader "S" { uniform token info:id = "UsdPreviewSurface"
                    float inputs:roughness = 0.25
                    token outputs:surface } }
            \(mesh("M", height: 1).replacingOccurrences(of: "{\n", with: "{\n rel material:binding = </Ваза/Glas>\n"))
        }
        def "Copy" (references = </Ваза>) {}
        """
        let payload = try read(source, "usda")
        XCTAssertEqual(payload.meshes.map { payload.materials[Int($0.material)].roughness }, [0.25, 0.25])
    }

    func testAnArchiveInsideAnArchiveIsRead() throws {
        let part = Data(("#usda 1.0\n" + mesh("Part", height: 2)).utf8)
        let inner = try BoundedZip.store([("root.usda", Data("#usda 1.0\ndef \"Inner\" (references = @./parts/part.usda@) {}\n".utf8)), ("parts/part.usda", part)])
        let outer = try BoundedZip.store([("a.usda", Data("#usda 1.0\ndef \"A\" (references = @0/inner.usdz@) {}\ndef \"B\" (references = @0/broken.usdz@) {}\n".utf8)),
                                          ("0/inner.usdz", inner), ("0/broken.usdz", inner.prefix(60))])
        XCTAssertEqual(try ModelReader.payload(from: outer, format: "usdz").meshes.map(\.positions), [[0, 0, 0, 1, 0, 0, 0, 2, 0]])
    }

    func testUsdzRejectsTruncatedNestedEocdSpoofedHeadersAndDuplicates() throws {
        let scene = Data(("#usda 1.0\n" + mesh("M", height: 1)).utf8)
        let inner = try BoundedZip.store([("root.usda", scene)])
        let outer = try BoundedZip.store([("a.usda", scene), ("0/inner.usdz", inner)])
        let truncated = Data(outer.prefix(outer.count - 30))
        XCTAssertThrowsError(try ModelReader.payload(from: truncated, format: "usdz")) { XCTAssertEqual($0 as? ModelReaderError, .malformed) }
        var spoofedName = [UInt8](inner)
        spoofedName[30] ^= 1
        XCTAssertThrowsError(try ModelReader.payload(from: Data(spoofedName), format: "usdz")) { XCTAssertEqual($0 as? ModelReaderError, .malformed) }
        let duplicate = try BoundedZip.store([("root.usda", scene), ("root.usda", scene)])
        XCTAssertThrowsError(try ModelReader.payload(from: duplicate, format: "usdz")) { XCTAssertEqual($0 as? ModelReaderError, .malformed) }
    }

    func testHugeBinaryCountsFailBeforeAllocating() {
        var stl = Data(count: 80)
        stl.append(contentsOf: littleEndian(.max))
        stl.append(Data(count: 50))
        XCTAssertThrowsError(try ModelReader.payload(from: stl, format: "stl"))
        for header in ["PXR-USDC", "PK\u{3}\u{4}"] {
            var data = Data(header.utf8)
            data.append(Data(repeating: 0xff, count: 200))
            XCTAssertThrowsError(try ModelReader.payload(from: data, format: "usdz"), header)
        }
    }

    func testCompressedArchiveEntriesAreRefused() throws {
        var archive = [UInt8](try XCTUnwrap(try fixtures().first { $0.name == "two_bone.usdz" }).data)
        let central = try XCTUnwrap((0 ..< archive.count - 4).first { Array(archive[$0 ..< $0 + 4]) == [0x50, 0x4b, 0x01, 0x02] })
        archive[central + 10] = 8
        XCTAssertThrowsError(try ModelReader.payload(from: Data(archive), format: "usdz")) {
            XCTAssertEqual($0 as? ModelReaderError, .unsupportedFormat)
        }
    }

    func testEveryTruncationReturns() throws {
        for (name, data) in try fixtures() {
            let step = max(1, data.count / 3000)
            for length in stride(from: 0, to: data.count, by: step) {
                check(data.prefix(length), (name as NSString).pathExtension, name)
            }
        }
    }

    func testMutationFuzzNeverCrashes() throws {
        let seconds = ProcessInfo.processInfo.environment["MODEL_FUZZ_SECONDS"].flatMap(Double.init)
        let seeds = try fixtures()
        let extremes: [UInt32] = [0, 1, 2, 3, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0xffff_fffe, 0x7f80_0000, 0x7fc0_0000]
        let tokens = ["-1", "nan", "1e39", "4000000000", "[", "]", "(", ")", "{", "}", "<", ">", "@", "\"", "/", "..", "def ", "references", "\n"]
        var generator = SystemRandomNumberGenerator()
        let deadline = Date().addingTimeInterval(seconds ?? 0)
        var round = 0
        var slowest = 0.0
        var slowestName = ""
        while round < 4000 || Date() < deadline {
            let (name, seed) = seeds[round % seeds.count]
            round += 1
            var data = seed
            for _ in 0 ..< Int.random(in: 1 ... 4, using: &generator) where data.count > 8 {
                let offset = Int.random(in: 0 ..< data.count - 4, using: &generator)
                switch Int.random(in: 0 ..< 5, using: &generator) {
                case 0:
                    data[offset] ^= UInt8(1 << Int.random(in: 0 ..< 8, using: &generator))
                case 1:
                    data.replaceSubrange(offset ..< offset + 4, with: littleEndian(extremes.randomElement(using: &generator)!))
                case 2:
                    data[offset] = UInt8.random(in: 0 ... 255, using: &generator)
                case 3:
                    data.replaceSubrange(offset ..< offset, with: Data(tokens.randomElement(using: &generator)!.utf8))
                default:
                    data.removeSubrange(offset ..< min(data.count, offset + Int.random(in: 1 ... 64, using: &generator)))
                }
            }
            let start = Date()
            check(data, (name as NSString).pathExtension, name)
            let spent = Date().timeIntervalSince(start)
            if spent > slowest {
                slowest = spent
                slowestName = name
            }
        }
        print("fuzz: \(round) inputs, slowest \(slowest) s (\(slowestName))")
        XCTAssertLessThan(slowest, 20)
    }

    private func check(_ data: Data, _ format: String, _ name: String) {
        var limits = ModelPreviewLimits.untrusted
        limits.maxFileSize = 1 << 24
        guard let payload = try? ModelReader.payload(from: Data(data), format: format, limits: limits) else { return }
        XCTAssertNoThrow(try payload.validate(limits: limits), name)
    }

    private func bomb() -> String {
        var text = "#usda 1.0\ndef \"P0\" { def Mesh \"M\" {} }\n"
        for level in 1 ... 30 {
            text += "def \"P\(level)\" { def \"a\" (references = </P\(level - 1)>) {}\n def \"b\" (references = </P\(level - 1)>) {} }\n"
        }
        return text
    }

    private func littleEndian(_ value: UInt32) -> [UInt8] {
        [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private func fixtures() throws -> [(name: String, data: Data)] {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var result: [(name: String, data: Data)] = []
        for directory in ["ModelPreviewReadersTests/Fixtures", "ModelPreviewCoreTests/Fixtures"] {
            let folder = tests.appendingPathComponent(directory)
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
                result.append((name, try Data(contentsOf: folder.appendingPathComponent(name))))
            }
        }
        result.append(("quad.usda", Data(quad.utf8)))
        result.append(("tri.obj", Data("mtllib a.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvn 0 0 1\nusemtl a\nf 1/1/1 2/1/1 3/1/1\n".utf8)))
        result.append(("tri.ply", Data("ply\nformat binary_little_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n".utf8) + Data(count: 36) + Data([3, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0])))
        result.append(("tri.stl", Data(count: 80) + Data(littleEndian(1)) + Data(count: 50)))
        return result
    }
}
