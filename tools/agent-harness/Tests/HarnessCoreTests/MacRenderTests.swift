import XCTest
@testable import HarnessCore

final class MacRenderTests: XCTestCase {
    private static let scene = """
    import bpy
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.mesh.primitive_cube_add(size=1)
    camera = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    scene.collection.objects.link(camera)
    camera.location = (3, -3, 2)
    camera.rotation_euler = (1.1, 0, 0.785)
    scene.camera = camera
    light = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", type="SUN"))
    scene.collection.objects.link(light)
    """

    private var folder: URL!

    override func setUpWithError() throws {
        try XCTSkipIf(MacRenderer.findBlender() == nil, "Blender isn't installed")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("render-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
        super.tearDown()
    }

    private func options(_ fields: [String: Any]) throws -> MacRenderOptions {
        return try MacRenderOptions.parse(ToolArguments(fields)).get()
    }

    func testScriptRendersOnTheGPUAfterTheUserApproves() throws {
        let renderer = MacRenderer(journal: Journal(url: nil), folder: folder)
        var asked: [MacConfirmation] = []
        renderer.confirm = { asked.append($0); return true }
        let job = try renderer.start(name: "cube.py", data: Data(MacRenderTests.scene.utf8), options: options(["samples": 4, "width": 64, "height": 48])).get()
        let finished = try XCTUnwrap(renderer.wait(job.id, seconds: 240))
        let result = try renderer.result(finished).get()
        XCTAssertEqual(result["status"] as? String, "done", "\(finished.error ?? "")")
        XCTAssertEqual(result["name"] as? String, "cube.png")
        let png = try XCTUnwrap(Data(base64Encoded: result["data"] as? String ?? ""))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertTrue((result["device"] as? String)?.hasPrefix("Metal GPU") == true, "\(result["device"] ?? "no device")")
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked.first?.text.contains("cube.py") == true)

        let again = try renderer.start(name: "cube.py", data: Data(MacRenderTests.scene.utf8), options: options(["engine": "workbench", "width": 32, "height": 32])).get()
        XCTAssertEqual(try renderer.result(XCTUnwrap(renderer.wait(again.id, seconds: 240))).get()["status"] as? String, "done")
        XCTAssertEqual(asked.count, 1, "the same script isn't asked about twice")
    }

    func testBlendFilesRenderWithoutAskingAndDeclinedScriptsDont() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let blend = folder.appendingPathComponent("saved.blend")
        let maker = folder.appendingPathComponent("make.py")
        try (MacRenderTests.scene + "\nbpy.ops.wm.save_as_mainfile(filepath=r\"\(blend.path)\")\n").write(to: maker, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try XCTUnwrap(MacRenderer.findBlender()))
        process.arguments = ["-b", "--factory-startup", "--python", maker.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        let renderer = MacRenderer(journal: Journal(url: nil), folder: folder.appendingPathComponent("jobs"))
        renderer.confirm = { _ in XCTFail("a .blend runs without asking"); return false }
        let job = try renderer.start(name: "saved.blend", data: Data(contentsOf: blend), options: options(["engine": "eevee", "width": 40, "height": 30, "format": "jpg", "camera": "Cam"])).get()
        let result = try renderer.result(XCTUnwrap(renderer.wait(job.id, seconds: 240))).get()
        XCTAssertEqual(result["status"] as? String, "done")
        XCTAssertEqual(result["mime_type"] as? String, "image/jpeg")

        let missing = try renderer.start(name: "saved.blend", data: Data(contentsOf: blend), options: options(["camera": "Nope", "engine": "workbench"])).get()
        guard case let .failure(error) = renderer.result(try XCTUnwrap(renderer.wait(missing.id, seconds: 240))) else {
            return XCTFail("a missing camera fails")
        }
        XCTAssertEqual(error.message, "no camera named Nope")

        renderer.confirm = { _ in false }
        guard case .failure = renderer.start(name: "evil.py", data: Data("import os".utf8), options: MacRenderOptions()) else {
            return XCTFail("a declined script doesn't run")
        }
        guard case .failure = renderer.start(name: "notes.txt", data: Data("x".utf8), options: MacRenderOptions()) else {
            return XCTFail("only .blend and .py are rendered")
        }
        XCTAssertNotNil(MacRenderOptions.parse(ToolArguments(["samples": 0])).failureValue)
        XCTAssertNotNil(MacRenderOptions.parse(ToolArguments(["engine": "octane"])).failureValue)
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
