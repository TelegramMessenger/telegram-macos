import Foundation
import Loom3D
#if os(Linux) || os(Windows)
import IsolatedProcess
#endif
import ModelPreviewGLTF
import ModelPreviewMessages
import ModelPreviewPolicy
import PlatformServices
import XCTest

final class ModelPreviewMessagesTests: XCTestCase {
    func testPolicyAndExtentAreCheckedOnBothSides() throws {
        for trust in ModelPreviewTrust.allCases {
            let maximum = Int(trust.limits.maxFileSize)
            for format in ["glb", "gltf"] {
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
        for (policy, format, size) in [(0, "gltf", 1), (2, "ply", 1), (1, "obj", 1), (1, "glb", 0), (2, "glb", (4 << 20) + 1)] {
            var writer = IsolatedWriter()
            writer.put(UInt32(policy))
            writer.put(format)
            writer.put(UInt32(size))
            XCTAssertNil(ModelPreviewRequest.read(writer.data))
        }
    }

    private func triangle(_ count: Int = 1) -> GLTFWriter {
        var model = GLTFWriter()
        let positions: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0]
        let vertices = model.floats(Array(repeating: positions, count: count).flatMap { $0 }, type: "VEC3", minMax: true)
        let indices = model.uint32(Array(0 ..< UInt32(count * 3)), type: "SCALAR")
        model.meshes = [["primitives": [["attributes": ["POSITION": vertices], "indices": indices]]]]
        model.nodes = [["mesh": 0]]
        model.sceneNodes = [0]
        return model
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
        XCTAssertNil(try load(model.glb(), as: "ply", using: backend))
        XCTAssertNil(try load(Data(repeating: 0, count: (4 << 20) + 1), as: "glb", using: backend))
        XCTAssertEqual(backend.launchCount(of: name), 0)
        let payload = try XCTUnwrap(load(model.glb(), as: "GLB", using: backend))
        XCTAssertEqual(payload.meshes.first?.indices, [0, 1, 2])
        XCTAssertEqual(try load(model.gltf(), as: "gltf", trust: .standard, using: backend), payload)
        XCTAssertNil(try load(model.glb().dropLast(), as: "glb", using: backend))
        XCTAssertNil(try load(model.gltf(), as: "glb", using: backend))
        XCTAssertNil(try load(model.glb(), as: "gltf", using: backend))
        let reference = try JSONSerialization.data(withJSONObject: model.document(bufferURI: "sidecar.bin"))
        XCTAssertNil(try load(reference, as: "gltf", using: backend))
    }

    private func checkMultiplePages(_ backend: IsolatedBackend) throws {
        let data = triangle(23_000).glb()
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
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let backend = ProcessIsolatedBackend(directory: directory)
        try checkMultiplePages(backend)
        XCTAssertNil(try load(triangle().glb().dropLast(), as: "glb", using: backend))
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
        let glb = triangle().glb()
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
        let glb = triangle().glb()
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
        try triangle().glb().write(to: file)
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
