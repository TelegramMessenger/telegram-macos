import Foundation
#if os(Linux) || os(Windows)
import IsolatedProcess
import IsolatedServiceChecks
#endif
import ModelPreviewGLTF
import ModelPreviewMessages
import ModelPreviewPolicy
import ModelPreviewReaders
import PlatformServices
import XCTest

final class ModelPreviewMessagesTests: XCTestCase {
    func testPolicyAndExtentAreCheckedOnBothSides() throws {
        for trust in ModelPreviewTrust.allCases {
            let maximum = Int(trust.limits.maxFileSize)
            for format in ModelPreviewTrust.portableFormats where trust == .standard || ModelPreviewLimits.pluginExtensions.contains(format) {
                let request = try XCTUnwrap(ModelPreviewRequest(trust: trust, format: format, count: maximum))
                let read = try XCTUnwrap(ModelPreviewRequest.read(request.encoded))
                XCTAssertEqual(read.trust, trust)
                XCTAssertEqual(read.format, format)
                XCTAssertEqual(read.count, maximum)
                XCTAssertNil(ModelPreviewRequest.read(request.encoded + Data([0])))
                XCTAssertNil(ModelPreviewRequest.read(request.encoded.dropLast()))
                XCTAssertNil(ModelPreviewRequest(trust: trust, format: format, count: maximum + 1))
            }
        }
        for (policy, format, size) in [(0, "gltf", 1), (2, "ply", 1), (2, "stl", 1), (1, "fbx", 1), (1, "glb", 0), (2, "glb", (4 << 20) + 1)] {
            var writer = IsolatedWriter()
            writer.put(UInt32(policy))
            writer.put(format)
            writer.put(UInt32(size))
            XCTAssertNil(ModelPreviewRequest.read(writer.data))
        }
    }

    private func words(_ values: [UInt32]) -> Data { Data(values.flatMap { word in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: word >> $0) } }) }
    private func gltf(_ count: Int = 1, uri: String? = nil) -> Data {
        Data((#"{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],"accessors":"#
            + #"[{"bufferView":0,"componentType":5126,"count":\#(count * 3),"type":"VEC3","min":[0,0,0],"max":[1,1,0]},{"bufferView":1,"componentType":5125,"count":\#(count * 3),"type":"SCALAR"}],"#
            + #""bufferViews":[{"buffer":0,"byteLength":\#(count * 36)},{"buffer":0,"byteOffset":\#(count * 36),"byteLength":\#(count * 12)}],"#
            + #""buffers":[{"byteLength":\#(count * 48)\#(uri.map { #","uri":"\#($0)""# } ?? "")}]}"#).utf8)
    }

    private func triangle(_ count: Int = 1) -> (glb: Data, gltf: Data) {
        let bin = words((0 ..< count * 9).map { [3, 7].contains($0 % 9) ? Float(1).bitPattern : 0 } + Array(0 ..< UInt32(count * 3)))
        let text = gltf(count), json = text + Data(repeating: 32, count: -text.count & 3), sizes = [json.count, bin.count].map(UInt32.init)
        let glb = words([0x4654_6C67, 2, 28 + sizes[0] + sizes[1], sizes[0], 0x4E4F_534A]) + json + words([sizes[1], 0x004E_4942]) + bin
        return (glb, gltf(count, uri: "data:application/octet-stream;base64," + bin.base64EncodedString()))
    }

    private func load(_ data: Data, as format: String, trust: ModelPreviewTrust = .plugin,
                      using backend: IsolatedBackend) throws -> ModelPreviewPayload? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(format)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let platform = Platform.headless(isolatedHelpers: backend)
        let client = ModelPreviewClient(timeout: 8) { platform.isolatedService(ModelPreviewRequest.helper) }
        let done = expectation(description: "Received one complete model or failed")
        done.assertForOverFulfill = true
        var result: ModelPreviewPayload?
        let observation = client.load(file, trust: trust) {
            result = $0
            done.fulfill()
        }
        withExtendedLifetime(observation) { wait(for: [done], timeout: 10) }
        return result
    }

    func testTriangleAndInvalidImports() throws {
        let backend = HeadlessIsolatedHelpers()
        let name = ModelPreviewRequest.helper.name
        backend.handleChannels(name, ModelPreviewGLTF.host)
        let model = triangle()
        XCTAssertNil(try load(model.glb, as: "ply", using: backend))
        XCTAssertNil(try load(Data(repeating: 0, count: (4 << 20) + 1), as: "glb", using: backend))
        XCTAssertEqual(backend.launchCount(of: name), 0)
        let payload = try XCTUnwrap(load(model.glb, as: "GLB", using: backend))
        XCTAssertEqual(payload.meshes.first?.indices, [0, 1, 2])
        XCTAssertEqual(try load(model.gltf, as: "gltf", trust: .standard, using: backend), payload)
        XCTAssertNil(try load(model.glb.dropLast(), as: "glb", using: backend))
        XCTAssertNil(try load(model.gltf, as: "glb", using: backend))
        XCTAssertNil(try load(model.glb, as: "gltf", using: backend))
        XCTAssertNil(try load(gltf(uri: "sidecar.bin"), as: "gltf", using: backend))
    }

    private func samples() throws -> [(format: String, data: Data)] {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let crate = try Data(contentsOf: tests.appendingPathComponent("ModelPreviewReadersTests/Fixtures/material.usdc"))
        let archive = try Data(contentsOf: tests.appendingPathComponent("ModelPreviewCoreTests/Fixtures/hero.usdz"))
        let mesh = "#usda 1.0\ndef Mesh \"M\" {\n point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0)]\n int[] faceVertexCounts = [3]\n int[] faceVertexIndices = [0, 1, 2]\n}\n"
        let texts = [
            ("obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 3 4\n"),
            ("stl", "solid s\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 1 1 0\nendloop\nendfacet\nendsolid s\n"),
            ("ply", "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\n"
                + "property list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n1 1 0\n3 0 1 2\n"),
            ("usda", mesh),
        ]
        let corners = [0, 0, 0, 1, 0, 0, 1, 1, 0].map { Float($0).bitPattern }
        let stl = Data(count: 80) + words([1, 0, 0, Float(1).bitPattern] + corners) + Data(count: 2)
        let ply = Data(("ply\nformat binary_little_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\n"
            + "element face 1\nproperty list uchar int vertex_indices\nend_header\n").utf8) + words(corners) + Data([3]) + words([0, 1, 2])
        return texts.map { ($0.0, Data($0.1.utf8)) } + [("stl", stl), ("ply", ply), ("usdc", crate), ("usd", crate), ("usdz", archive)]
    }

    private func checkReaderFormats(_ backend: IsolatedBackend) throws {
        for (format, data) in try samples() {
            let resources = ModelReaderResources(texture: { image, _ in ModelPreviewGLTF.texture(image, limits: .standard) })
            let direct = try ModelReader.payload(from: data, format: format, limits: .standard, resources: resources)
            let payload = try XCTUnwrap(load(data, as: format, trust: .standard, using: backend), format)
            XCTAssertEqual(payload, direct, format)
            guard format == "usdz" else { continue }
            let texture = try XCTUnwrap(payload.textures.first)
            XCTAssertEqual([texture.width, texture.height], [64, 64])
            XCTAssertEqual([UInt8](texture.pixels.prefix(4)), [245, 206, 172, 255])
            XCTAssertEqual([UInt8](texture.pixels.suffix(4)), [54, 134, 245, 255])
            XCTAssertTrue(payload.materials.contains { $0.texture == 0 })
        }
    }

    func testTheHelperReadsTheOtherFormatsAsTheReadersDo() throws {
        XCTAssertEqual(ModelPreviewTrust.portableFormats, ModelPreviewTrust.gltfFormats.union(ModelReader.formats))
        let backend = HeadlessIsolatedHelpers()
        backend.handleChannels(ModelPreviewRequest.helper.name, ModelPreviewGLTF.host)
        try checkReaderFormats(backend)
    }

    func testDamagedCutAndOversizedModelsAreRefused() throws {
        let backend = HeadlessIsolatedHelpers()
        let name = ModelPreviewRequest.helper.name
        backend.handleChannels(name, ModelPreviewGLTF.host)
        XCTAssertNil(try load(Data(count: (4 << 20) + 1), as: "obj", using: backend))
        XCTAssertEqual(backend.launchCount(of: name), 0)
        for (format, data) in try samples() {
            XCTAssertNil(try load(Data("not a model".utf8), as: format, trust: .standard, using: backend), format)
            XCTAssertNil(try load(data.prefix(data.count / 3), as: format, trust: .standard, using: backend), format)
        }
        let dense = Data(("v 0 0 0\nv 1 0 0\nv 0 1 0\n" + String(repeating: "f 1 2 3\n", count: ModelPreviewLimits.plugin.maxTriangles + 1)).utf8)
        XCTAssertNil(try load(dense, as: "obj", using: backend))
        XCTAssertEqual(try load(dense, as: "obj", trust: .standard, using: backend)?.meshes.first?.triangleCount, ModelPreviewLimits.plugin.maxTriangles + 1)
    }

    private func checkMultiplePages(_ backend: IsolatedBackend) throws {
        let data = triangle(23_000).glb
        XCTAssertGreaterThan(data.count, ModelPreviewPages.size)
        let payload = try XCTUnwrap(load(data, as: "glb", using: backend))
        XCTAssertEqual(payload.meshes.first?.triangleCount, 23_000)
        XCTAssertGreaterThan(payload.encoded().count, ModelPreviewPages.size)
        XCTAssertEqual(try ModelPreviewGLTF.payload(data: data, limits: .plugin), payload)
    }

    func testMultiplePagesInBothDirections() throws {
        let backend = HeadlessIsolatedHelpers()
        backend.handleChannels(ModelPreviewRequest.helper.name, ModelPreviewGLTF.host)
        try checkMultiplePages(backend)
    }

    #if os(Linux) || os(Windows)
    func testIsolatedModelPreviewService() throws {
        let name = ModelPreviewRequest.helper.name, directory = try IsolatedHelperFolder.make([name: name])
        defer { IsolatedHelperFolder.remove(directory) }
        let backend = ProcessIsolatedBackend(directory: directory)
        try checkMultiplePages(backend)
        try checkReaderFormats(backend)
        XCTAssertNil(try load(triangle().glb.dropLast(), as: "glb", using: backend))
    }

    func testAMissingHelperIsNoReasonToGiveUpOnAModel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = directory.appendingPathComponent("model")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try triangle().glb.write(to: file)
        let platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory))
        let client = ModelPreviewClient(timeout: 8) { platform.isolatedService(ModelPreviewRequest.helper) }
        let done = expectation(description: "The load ended")
        var failure: ModelPreviewClient.Failure?
        let observation = client.loadEncoded(file, fileExtension: "glb") { result, release in
            if case let .failure(error) = result { failure = error }
            release()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        observation.cancel()
        XCTAssertEqual(failure, .lost)
    }
    #endif

    private func responding(_ pages: [Data]) -> HeadlessIsolatedHelpers {
        let backend = HeadlessIsolatedHelpers()
        backend.handleChannels(ModelPreviewRequest.helper.name) {
            IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 1) { channel, _, _ in
                var pending = pages.makeIterator()
                return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
                    guard let channel else { return }
                    guard let page = pending.next() else { return channel.close() }
                    message.reply?(page)
                }, onEnd: {})
            }
        }
        return backend
    }

    func testClientRevalidatesMeshesAndTextures() throws {
        let glb = triangle().glb
        let valid = try ModelPreviewGLTF.payload(data: glb, limits: .plugin)
        func result(_ payload: ModelPreviewPayload) throws -> ModelPreviewPayload? {
            try load(glb, as: "glb", using: responding([ModelPreviewPages.page(payload.encoded(), at: 0)]))
        }
        XCTAssertEqual(try result(valid), valid)
        var invalid = valid
        invalid.meshes[0].indices[2] = 3
        XCTAssertNil(try result(invalid))
        invalid = valid
        invalid.meshes[0].positions[1] = .infinity
        XCTAssertNil(try result(invalid))
        invalid = valid
        let width = ModelPreviewLimits.plugin.maxTextureDimension + 1
        invalid.textures = [.init(width: width, height: 1, pixels: Data(count: 4 * width))]
        XCTAssertNoThrow(try invalid.validate(limits: .standard))
        XCTAssertNil(try result(invalid))
    }

    func testMissingRepeatedReorderedOrTruncatedPageNeverDeliversAMesh() throws {
        let glb = triangle().glb
        var payload = try ModelPreviewGLTF.payload(data: glb, limits: .plugin)
        payload.textures = [.init(width: 512, height: 512, pixels: Data(count: 512 * 512 * 4))]
        let data = payload.encoded()
        let first = ModelPreviewPages.page(data, at: 0)
        let last = ModelPreviewPages.page(data, at: ModelPreviewPages.size)
        let changed = ModelPreviewPages.page(data + Data([0]), at: ModelPreviewPages.size)
        XCTAssertEqual(try load(glb, as: "glb", using: responding([first, last])), payload)
        for pages in [[first], [last, first], [first, first], [first, last.dropLast()], [first, changed], [first, last + Data([0])]] {
            XCTAssertNil(try load(glb, as: "glb", using: responding(pages)))
        }
    }

    func testReplyBudgetIsReservedBeforeAccumulatingPages() throws {
        let admission = ModelPreviewAdmission(maximumReplyBytes: 3)
        let ticket = try XCTUnwrap(admission.take())
        var pages = ModelPreviewPages(maximum: 4, ticket: ticket)
        XCTAssertFalse(pages.append(ModelPreviewPages.page(Data(count: 5), at: 0)))
        XCTAssertFalse(pages.append(ModelPreviewPages.page(Data(count: 4), at: 0)))
        XCTAssertEqual(pages.received, 0)
        XCTAssertTrue(pages.append(ModelPreviewPages.page(Data(count: 3), at: 0)))
        XCTAssertEqual(pages.complete, Data(count: 3))
        let other = try XCTUnwrap(admission.take())
        XCTAssertFalse(other.reserve(1))
        ticket.finish()
        XCTAssertTrue(other.reserve(3))
    }

    func testUploadRequiresTheDeclaredExtentAndNextOffset() throws {
        let size = ModelPreviewPages.size
        let bytes = Data(repeating: 1, count: size + 1)
        let first = ModelPreviewPages.page(bytes, at: 0)
        let last = ModelPreviewPages.page(bytes, at: size)
        var input = ModelPreviewPages(inputCount: bytes.count)
        XCTAssertFalse(input.append(last))
        XCTAssertFalse(input.append(ModelPreviewPages.page(bytes.dropLast(), at: 0)))
        XCTAssertFalse(input.append(first.dropLast()))
        XCTAssertTrue(input.append(first))
        XCTAssertNil(input.complete)
        XCTAssertFalse(input.append(first))
        XCTAssertTrue(input.append(last))
        XCTAssertEqual(input.complete, bytes)
        XCTAssertFalse(input.append(last))
    }

    func testCancellingDuringDownloadClosesTheChannelWithoutDelivering() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("glb")
        try triangle().glb.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let backend = HeadlessIsolatedHelpers()
        let waiting = expectation(description: "Requested the second page")
        let ended = expectation(description: "Import cancelled")
        backend.handleChannels(ModelPreviewRequest.helper.name) {
            IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 1) { _, _, _ in
                IsolatedChannel.Handlers(onMessage: { message in
                    if message.kind == ModelPreviewRequest.upload {
                        message.reply?(ModelPreviewPages.page(Data(count: ModelPreviewPages.size + 1), at: 0))
                    } else {
                        waiting.fulfill()
                    }
                }, onEnd: { ended.fulfill() })
            }
        }
        let platform = Platform.headless(isolatedHelpers: backend)
        let client = ModelPreviewClient { platform.isolatedService(ModelPreviewRequest.helper) }
        let observation = client.load(file) { _ in XCTFail("Delivered a cancelled model") }
        wait(for: [waiting], timeout: 3)
        observation.cancel()
        wait(for: [ended], timeout: 3)
    }
}
