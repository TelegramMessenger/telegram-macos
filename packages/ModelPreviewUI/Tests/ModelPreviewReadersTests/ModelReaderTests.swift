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

    private func read(_ text: String, _ format: String, limits: ModelPreviewLimits = .standard) throws -> Data {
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
            let summary = try ModelPreviewSummary(read(source, format), limits: .standard)
            XCTAssertEqual(summary.triangles, 2, format)
            XCTAssertEqual(summary.upper.max(), 1, format)
            XCTAssertEqual(summary.lower.min(), 0, format)
        }
    }

    func testFixturesFromTheTestBundleAreRead() throws {
        for (name, data) in try fixtures() {
            XCTAssertNoThrow(try ModelPreviewSummary(ModelReader.payload(from: data, format: (name as NSString).pathExtension), limits: .standard), name)
        }
    }

    func testSmallGlbIsReadWithoutADisplay() throws {
        let binary = floats([0, 0, 0, 1, 0, 0, 0, 1, 0])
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
        let summary = try ModelPreviewSummary(payload, limits: .untrusted)
        XCTAssertEqual([summary.meshes, summary.vertices, summary.triangles], [1, 3, 1])
        XCTAssertNotNil(payload.range(of: binary))
    }

    func testSublayersThatIncludeEachOtherEnd() throws {
        let resources = ModelReaderResources(file: { path, _ in
            Data(("#usda 1.0\n(\n subLayers = [@b.usda@, @a.usda@]\n)\n" + self.mesh(path == "a.usda" ? "A" : "B", height: 1)).utf8)
        })
        let payload = try ModelReader.payload(from: Data("#usda 1.0\n(\n subLayers = [@a.usda@]\n)\n".utf8), format: "usda", resources: resources)
        XCTAssertEqual(try ModelPreviewSummary(payload, limits: .standard).meshes, 2)
    }

    private func mesh(_ path: String, height: Int) -> String {
        let names = path.split(separator: "/")
        let body = "def Mesh \"\(names.last!)\" {\n point3f[] points = [(0, 0, 0), (1, 0, 0), (0, \(height), 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n}\n"
        return names.dropLast().reversed().reduce(body) { "def Xform \"\($1)\" {\n\($0)}\n" }
    }

    func testLinesOfAnyKindAreReadTheSame() throws {
        let plain = try read("v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 3//1 4//1\n", "obj")
        for text in ["v 0 0 0\r\nv 1 0 0\r\nv 1 1 0\r\nv 0 1 0\r\nvn 0 0 1\r\nf 1//1 2//1 3//1 4//1",
                     "# a\n  v 0 0 0 # b\nv\t1 0 0#c\rv 1 1 0\n\n\0v 5 5 5\nv 0 1 0\nvn 0 0 1\nf 1//1 2//1 \\\n3//1 4//1 # d\n",
                     "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nvn 0 0 1\nf -4//-1 -3//-1 -2//-1 -1//-1\n"] {
            XCTAssertEqual(try read(text, "obj"), plain, text)
        }
        XCTAssertEqual(try ModelPreviewSummary(plain, limits: .standard).vertices, 4)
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

    func testMaterialsShareTheSameTexture() throws {
        var decoded = 0
        let resources = ModelReaderResources(file: { path, _ in path == "a.png" ? Data([1]) : nil }, texture: { _, _ in
            decoded += 1
            return (1, 1, Data([1, 2, 3, 255]))
        })
        let part = { (name: String) in
            "def Material \"\(name)\" { token outputs:surface.connect = </\(name)/S.outputs:surface>\n def Shader \"S\" { uniform token info:id = \"UsdPreviewSurface\"\n color3f inputs:diffuseColor.connect = </\(name)/T.outputs:rgb>\n token outputs:surface }\n def Shader \"T\" { uniform token info:id = \"UsdUVTexture\"\n asset inputs:file = @./a.png@\n float3 outputs:rgb } }\n" +
                "def Mesh \"Mesh\(name)\" { point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n rel material:binding = </\(name)> }\n"
        }
        let payload = try ModelReader.payload(from: Data(("#usda 1.0\n" + part("A") + part("B")).utf8), format: "usda", resources: resources)
        XCTAssertEqual(payload[8 ..< 16], Data([2, 0, 0, 0, 1, 0, 0, 0]))
        XCTAssertEqual(payload[92 ..< 104], Data([1, 0, 0, 0, 1, 0, 0, 0, 1, 2, 3, 255]))
        XCTAssertEqual(decoded, 1)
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

    func testAnArchiveInsideAnArchiveIsRead() throws {
        let part = Data(("#usda 1.0\n" + mesh("Part", height: 2)).utf8)
        let inner = try BoundedZip.store([("root.usda", Data("#usda 1.0\ndef \"Inner\" (references = @./parts/part.usda@) {}\n".utf8)), ("parts/part.usda", part)])
        let outer = try BoundedZip.store([("a.usda", Data("#usda 1.0\ndef \"A\" (references = @0/inner.usdz@) {}\ndef \"B\" (references = @0/broken.usdz@) {}\n".utf8)),
                                          ("0/inner.usdz", inner), ("0/broken.usdz", inner.prefix(60))])
        let payload = try ModelReader.payload(from: outer, format: "usdz")
        XCTAssertEqual(try ModelPreviewSummary(payload, limits: .standard).meshes, 1)
        XCTAssertNotNil(payload.range(of: floats([0, 0, 0, 1, 0, 0, 0, 2, 0])))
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
        XCTAssertNoThrow(try ModelPreviewSummary(payload, limits: limits), name)
    }

    private func bomb() -> String {
        var text = "#usda 1.0\ndef \"P0\" { def Mesh \"M\" {} }\n"
        for level in 1 ... 30 {
            text += "def \"P\(level)\" { def \"a\" (references = </P\(level - 1)>) {}\n def \"b\" (references = </P\(level - 1)>) {} }\n"
        }
        return text
    }

    private func floats(_ values: [Float]) -> Data { Data(values.flatMap { littleEndian($0.bitPattern) }) }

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
