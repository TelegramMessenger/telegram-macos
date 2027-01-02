import Foundation
import InputDataUI
import Loom3D
import LoomGLTF
import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import XCTest
import ModelPreviewCore
@testable import GalleryModels

private enum Lighting: UInt32 { case blinn, physicallyBased, lambert, phong, constant }
private typealias Mesh = (positions: [Float], normals: [Float], texcoords: [Float], indices: [UInt32], material: Int32)
private typealias Material = (color: SIMD4<Float>, texture: Int32, lighting: Lighting, isDoubleSided: Bool)
private typealias Texture = (width: UInt32, height: UInt32, pixels: Data)

final class ModelPreviewSceneTests: XCTestCase {
    private struct Camera {
        var yaw: Float, pitch: Float, radius: Float = 1, zoom: Float = 1
        var value: Value { ["yaw": .double(Double(yaw)), "pitch": .double(Double(pitch)), "zoom": .double(Double(zoom)), "target": [0, 0, 0]] }
    }

    private struct Picture {
        let width: Int, height: Int, pixels: [UInt8]

        func color(_ x: Double, _ y: Double) -> [Int] {
            let at = (Int(Double(height) * y) * width + Int(Double(width) * x)) * 4
            return pixels[at ..< at + 4].map(Int.init)
        }

        var share: Double { Double(stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] > 128 }.count) / Double(width * height) }
    }

    private static let white: Material = (SIMD4(1, 1, 1, 1), -1, .lambert, false)

    private func opened(_ meshes: [Mesh], _ materials: [Material], _ textures: [Texture] = []) -> ModelPreviewScene? {
        func bytes(_ words: [UInt32]) -> Data { Data(words.flatMap { word in [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: word >> $0) } }) }
        var data = bytes([0x334D_4754, 1, UInt32(materials.count), UInt32(textures.count), UInt32(meshes.count)])
        for (color, texture, lighting, isDoubleSided) in materials {
            data += bytes([color.x, color.y, color.z, color.w, 0, 1].map(\.bitPattern) + [UInt32(bitPattern: texture), lighting.rawValue, isDoubleSided ? 1 : 0])
        }
        for texture in textures { data += bytes([texture.width, texture.height]) + texture.pixels }
        for mesh in meshes {
            data += bytes([UInt32(mesh.positions.count / 3), UInt32(mesh.indices.count / 3), (mesh.normals.isEmpty ? 0 : 1) | (mesh.texcoords.isEmpty ? 0 : 2), UInt32(bitPattern: mesh.material)])
            data += bytes((mesh.positions + mesh.normals + mesh.texcoords).map(\.bitPattern) + mesh.indices)
        }
        return ModelPreviewScene(data)
    }

    private func scene(_ mesh: Mesh, _ material: Material, _ textures: [Texture] = []) throws -> ModelPreviewScene { try XCTUnwrap(opened([mesh], [material], textures)) }

    private func square(_ material: Int32 = 0, texcoords: [Float] = [0, 1, 1, 1, 1, 0, 0, 0], indices: [UInt32] = [0, 1, 2, 0, 2, 3], side: Float = 1) -> Mesh {
        ([-side, -side, 0, side, -side, 0, side, side, 0, -side, side, 0], [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1], texcoords, indices, material)
    }

    private func facing(_ yaw: Float = 0, pitch: Float = 0, radius: Float = 1) -> Camera { Camera(yaw: yaw, pitch: pitch, radius: radius) }

    private func picture(_ scene: ModelPreviewScene, wireLevel: Int? = nil, _ camera: Camera? = nil, _ look: String = "studio", isDark: Bool = false,
                         angle: Value = 0, width: CGFloat = 64, height: CGFloat = 64) throws -> Picture {
        let camera = camera ?? facing()
        let picture = try XCTUnwrap(scene.pixels(radius: camera.radius, ["orbit": camera.value, "look": .string(look), "dark": .bool(isDark), "angle": angle],
                                                 size: CGSize(width: width, height: height), scale: 1, wireLevel: wireLevel))
        return Picture(width: picture.width, height: picture.height, pixels: picture.pixels)
    }

    func testPreviewsASmallGLTFFileWithoutAWindow() throws {
        let payload = try GLTFImporter.payload(from: DemoGLTF3D.glb(), options: GLTFImportOptions(limits: .standard))
        let preview = LoomModelPreview(), model = try ModelPreviewModel(data: payload, preview: preview), scene = try XCTUnwrap(model.content as? ModelPreviewScene)
        let camera = Camera(yaw: .pi / 5, pitch: 0.38, radius: model.radius), size = CGSize(width: 80, height: 60)
        let picture = try picture(scene, camera, width: 80, height: 60)
        XCTAssertGreaterThan(picture.color(0.5, 0.5)[3], 200)
        for corner in [picture.color(0, 0), picture.color(0.99, 0), picture.color(0, 0.99), picture.color(0.99, 0.99)] { XCTAssertEqual(corner, [0, 0, 0, 0]) }
        XCTAssertGreaterThan(picture.share, 0.05)
        XCTAssertLessThan(picture.share, 0.9)
        let snapshot = try XCTUnwrap(preview.renderSnapshot(model: scene, radius: model.radius, size: size, scale: 2, isDark: false)), image = snapshot.image as! LoomPixelImage
        XCTAssertEqual([snapshot.pixelsWide, snapshot.pixelsHigh, image.width, image.height, snapshot.byteCost], [160, 120, 160, 120, 160 * 120 * 4])
        let home = try XCTUnwrap(scene.pixels(radius: model.radius, [:], size: size, scale: 1)).pixels
        XCTAssertTrue(zip(home, picture.pixels).allSatisfy { abs(Int($0) - Int($1)) <= 1 })
        let plate = try self.scene(square(), Self.white), near = try self.picture(plate, facing()).share, far = try self.picture(plate, facing(radius: 2)).share
        XCTAssertEqual(far, near / 4, accuracy: 0.01)
        XCTAssertNil(preview.renderSnapshot(model: NSObject(), radius: model.radius, size: size, scale: 1, isDark: false))
    }

    func testTheThreeLightingsAndTheThemeLightAModelLikeBefore() throws {
        func grey(_ lighting: Lighting) throws -> ModelPreviewScene { try scene(square(), (SIMD4(0.5, 0.5, 0.5, 1), -1, lighting, false)) }
        for (lighting, isDark, expected) in [("studio", false, 137), ("soft", false, 128), ("dramatic", false, 99), ("studio", true, 134), ("dramatic", true, 97)] {
            for model in [Lighting.blinn, .lambert, .phong] {
                let color = try picture(grey(model), nil, lighting, isDark: isDark).color(0.5, 0.5)
                XCTAssertEqual(Double(color[0]), Double(expected), accuracy: 5, "\(lighting) \(isDark) \(model)")
                XCTAssertEqual([color[1], color[2], color[3]], [color[0], color[0], 255])
            }
            XCTAssertEqual(try picture(grey(.constant), nil, lighting, isDark: isDark).color(0.5, 0.5), [128, 128, 128, 255])
            XCTAssertGreaterThan(try picture(grey(.physicallyBased), nil, lighting, isDark: isDark).color(0.5, 0.5)[0], expected + 10)
        }
        for lighting in ["studio", "soft", "dramatic"] {
            for model in [Lighting.lambert, .physicallyBased] {
                let light = try picture(grey(model), nil, lighting).color(0.5, 0.5)[0], dark = try picture(grey(model), nil, lighting, isDark: true).color(0.5, 0.5)[0]
                XCTAssertGreaterThan(light, dark, "\(lighting) \(model)")
            }
        }
        func turned(_ yaw: Float, _ pitch: Float) throws -> Int { try picture(grey(.lambert), facing(yaw, pitch: pitch), "dramatic").color(0.5, 0.5)[0] }
        XCTAssertGreaterThan(try turned(0.6, 0), try turned(-0.6, 0) + 40)
        XCTAssertGreaterThan(try turned(0, -0.5), try turned(0, 0.5) + 10)
        let clear = try scene(square(), (SIMD4(0.5, 0.5, 0.5, 0.999), -1, .lambert, false))
        XCTAssertEqual(Double(try picture(clear, facing(-0.6), "dramatic").color(0.5, 0.5)[0]), 37, accuracy: 10)
    }

    func testThePictureKeepsTheOrderOfTheColors() throws {
        let red = try scene(square(), (SIMD4(1, 0, 0, 1), -1, .constant, false))
        let image = try XCTUnwrap(red.picture(radius: 1, ["orbit": facing().value], size: CGSize(width: 8, height: 8), scale: 1)).image as! LoomPixelImage
        var drawing = LoomPictureDrawing(size: CGSize(width: 8, height: 8), space: LoomColorSpace(name: LoomColorSpace.sRGB)), center: [UInt8] = []
        drawing.draw(image, in: drawing.bounds)
        _ = drawing.image { pixels, _, _, bytesPerRow in center = Array(pixels[4 * bytesPerRow + 16 ..< 4 * bytesPerRow + 20]) }
        XCTAssertEqual(center, [0, 0, 255, 255])
    }

    func testTheViewFromAboveAndBelowKeepsTheTurnOfTheCamera() throws {
        let marked: Texture = (2, 1, Data([255, 0, 0, 255, 0, 0, 255, 255]))
        let floor: Mesh = ([-1, 0, 1, 1, 0, 1, 1, 0, -1, -1, 0, -1], [0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0], [0, 1, 1, 1, 1, 0, 0, 0], [0, 1, 2, 0, 2, 3], 0)
        let scene = try scene(floor, (SIMD4(1, 1, 1, 1), 0, .constant, true), [marked])
        for side in [1, -1] as [Float] {
            let near = try picture(scene, facing(0.6, pitch: side * 1.5)), last = try picture(scene, facing(0.6, pitch: side * (.pi / 2 - 0.05)))
            XCTAssertLessThan(zip(near.pixels, last.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / near.pixels.count, 5)
        }
    }

    func testTexturesShowTheirFirstRowOnTopAndReplaceTheColor() throws {
        let colors: [[UInt8]] = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255], [255, 255, 255, 255]]
        for alpha in [1, 0.5] as [Float] {
            let top = [[UInt8]](repeating: colors[0], count: 4) + [[UInt8]](repeating: colors[1], count: 4), bottom = [[UInt8]](repeating: colors[2], count: 4) + [[UInt8]](repeating: colors[3], count: 4)
            let texture: Texture = (8, 8, Data((0 ..< 8).flatMap { ($0 < 4 ? top : bottom).flatMap { $0 } }))
            let material: Material = (SIMD4(0.2, 0.2, 0.2, alpha), 0, .constant, false)
            let picture = try picture(scene(square(), material, [texture]))
            for (index, point) in [(0.4, 0.4), (0.6, 0.4), (0.4, 0.6), (0.6, 0.6)].enumerated() {
                let color = picture.color(point.0, point.1)
                for part in 0 ..< 4 { XCTAssertEqual(Float(color[part]), Float(colors[index][part]) * alpha, accuracy: 3, "\(alpha) \(index) \(part)") }
            }
        }
    }

    func testAModelIsSeenFromBehindOnlyWhenItsMaterialHasTwoSides() throws {
        for isDoubleSided in [false, true] {
            let scene = try scene(square(), (SIMD4(1, 1, 1, 1), -1, .lambert, isDoubleSided))
            let front = try picture(scene).share
            XCTAssertEqual(front, 0.725, accuracy: 0.03)
            XCTAssertEqual(try picture(scene, facing(.pi)).share, isDoubleSided ? front : 0, accuracy: 0.01)
            XCTAssertEqual(try picture(scene, angle: 180).share, isDoubleSided ? front : 0, accuracy: 0.01)
            XCTAssertLessThan(try picture(scene, facing(.pi / 2)).share, 0.02)
        }
        let square = square(), center = SIMD3<Float>(5, 10, 15), moved = square.positions.enumerated().map { $0.element + center[$0.offset % 3] }
        XCTAssertEqual(try picture(scene((moved, square.normals, square.texcoords, square.indices, 0), Self.white)).pixels,
                       try picture(scene(square, Self.white)).pixels)
    }

    func testTheTurntableTurnsLikeACameraThatMovesTheOtherWay() throws {
        let marked: Texture = (2, 1, Data([255, 0, 0, 255, 0, 0, 255, 255]))
        let scene = try scene(square(), (SIMD4(1, 1, 1, 1), 0, .lambert, true), [marked])
        let turned = try picture(scene, angle: 40), moved = try picture(scene, facing(-40 * .pi / 180)), opposite = try picture(scene, facing(40 * .pi / 180))
        func difference(_ other: Picture) -> Int { zip(turned.pixels, other.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / turned.pixels.count }
        XCTAssertLessThanOrEqual(difference(moved), 1)
        XCTAssertGreaterThan(difference(opposite), 2)
    }

    func testTheTurntableNeedsFourteenSecondsAndAResetAQuarterOfASecond() throws {
        let scene = try scene(square(), Self.white), side = facing(.pi / 2).value
        let document = try LoomScreenSource.bundled(id: "model.viewer", bundle: .module).bundledDocument()
        let runtime = LoomRustSession(document: document, initialState: ["model": scene.opened(radius: 1), "status": "loaded", "orbit": side, "box": ["width": 64, "height": 64]], trust: .app)
        func shown(_ element: Element) -> Value? {
            if case .record = element.style.scene3d { return element.style.scene3d }
            return element.children.lazy.compactMap(shown).first
        }
        func ticks() throws -> Bool { try LoomRecordFields.flag(LoomRecordFields(XCTUnwrap(shown(runtime.root)))["ticks"]) }
        func run(_ seconds: Double) throws {
            for _ in 0 ..< Int((seconds / 0.05).rounded()) {
                if try ticks() { runtime.handle("tick", [.double(0.05)]) }
                _ = runtime.flush()
            }
        }
        func angle() -> Double { runtime.value(of: "angle")?.asDouble ?? -1 }
        func eye() -> [Double] {
            guard case let .record(scene)? = shown(runtime.root), case let .record(camera)? = scene["camera"], let position = camera["position"]?.asList else { return [] }
            return position.compactMap { $0.asDouble }
        }
        try run(1)
        XCTAssertEqual(angle(), 0)
        XCTAssertFalse(try ticks())
        runtime.publish("rotate", true)
        try run(3.5)
        XCTAssertTrue(try ticks())
        XCTAssertEqual(angle(), 90, accuracy: 3)
        try run(14)
        XCTAssertEqual(angle(), 90, accuracy: 3)
        runtime.publish("rotate", false)
        let start = eye()
        XCTAssertGreaterThan(start[0], 3)
        runtime.handle("reset")
        XCTAssertEqual(angle(), 0)
        XCTAssertEqual(eye(), start)
        try run(0.15)
        let between = eye()
        XCTAssertLessThan(between[0], start[0] - 0.1)
        XCTAssertGreaterThan(between[2], 0.1)
        try run(0.3)
        XCTAssertEqual(eye()[0], start[0] * cos(0.38) * sin(.pi / 5), accuracy: 0.001)
        XCTAssertEqual(eye()[2], start[0] * cos(0.38) * cos(.pi / 5), accuracy: 0.001)
        XCTAssertEqual(angle(), 0)
        XCTAssertFalse(try ticks())
    }

    func testTheWireframeShowsEdgesOfOnePixelAndIsBounded() throws {
        let scene = try scene(square(), Self.white), solid = try picture(scene, width: 200, height: 200)
        for zoom in [1, 4] as [Float] {
            let wire = try picture(scene, wireLevel: zoom == 1 ? -6 : -8, Camera(yaw: 0, pitch: 0, zoom: zoom), width: 200, height: 200)
            XCTAssertEqual(wire.color(0.52, 0.42)[3], 0)
            let row = (0 ..< 200).filter { wire.pixels[(80 * 200 + $0) * 4 + 3] > 0 }
            XCTAssertTrue((1 ... 12).contains(row.count), "\(row)")
        }
        XCTAssertLessThan(try picture(scene, wireLevel: -6, width: 200, height: 200).share, solid.share / 4)
    }

    func testAPageGetsAModelAndItsWireframeByNameWhileTheModelIsOpen() throws {
        let name = try autoreleasepool {
            let scene = try scene(square(), Self.white), name = try XCTUnwrap(LoomRecordFields(scene.opened(radius: 2))["name"]?.asString)
            XCTAssertEqual(ModelPreviewScene.payload(named: name), scene.payload(wireLevel: nil))
            XCTAssertEqual(ModelPreviewScene.payload(named: name + "/-6"), scene.payload(wireLevel: -6))
            XCTAssertNotEqual(scene.payload(wireLevel: -6), scene.payload(wireLevel: nil))
            XCTAssertNil(ModelPreviewScene.payload(named: "cube.glb"))
            return name
        }
        XCTAssertNil(ModelPreviewScene.payload(named: name))
    }

    func testPicturesOfOneModelAreMadeOnSeveralQueues() throws {
        let scene = try scene(square(), Self.white), expected = try picture(scene).pixels, lock = NSLock()
        var pictures: [[UInt8]] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let drawn = try? picture(scene).pixels
            lock.lock()
            pictures.append(drawn ?? [])
            lock.unlock()
        }
        XCTAssertEqual(pictures, Array(repeating: expected, count: 8))
    }

    func testStrangeModelsDrawNothingOrStayInTheFrame() throws {
        func scene(_ positions: [Float], _ indices: [UInt32], texture: Texture? = nil) -> ModelPreviewScene? {
            let mesh: Mesh = (positions, [], texture == nil ? [] : Array(repeating: 0.5, count: positions.count / 3 * 2), indices, texture == nil ? -1 : 0)
            return opened([mesh], texture == nil ? [] : [(SIMD4(1, 1, 1, 1), 0, .constant, true)], texture.map { [$0] } ?? [])
        }
        let triangle: [Float] = [-1, -1, 0, 1, -1, 0, 0, 1, 0]
        for (positions, indices) in [([], []), ([0, 0, 0], []), ([0, 0, 0], [0, 0, 0]), (triangle, [0, 1, 9]), (triangle, [0, 1]), ([.nan, 0, 0, 1, 0, 0, 0, 1, 0], [0, 1, 2]),
                                     ([.infinity, 0, 0, 1, 0, 0, 0, 1, 0], [0, 1, 2])] as [([Float], [UInt32])] {
            for wireLevel in [nil, -6] { XCTAssertEqual(try scene(positions, indices).map { try picture($0, wireLevel: wireLevel).share } ?? 0, 0) }
        }
        for size in [1e-30, 1e-6, 1, 1e6, 1e30] as [Float] {
            let picture = try picture(XCTUnwrap(scene(triangle.map { $0 * size }, [0, 1, 2])), facing(radius: size))
            XCTAssertGreaterThan(picture.share, 0.1, "\(size)")
            XCTAssertLessThan(picture.share, 0.9, "\(size)")
        }
        func texture(_ width: UInt32, _ height: UInt32, _ pixels: Int) -> Texture { (width, height, Data(repeating: 255, count: pixels * 4)) }
        XCTAssertEqual(try picture(XCTUnwrap(scene(triangle, [0, 1, 2], texture: texture(1, 1, 1)))).color(0.5, 0.5), [255, 255, 255, 255])
        XCTAssertNil(scene(triangle, [0, 1, 2], texture: texture(8192, 1, 8192)))
        XCTAssertNil(scene(triangle, [0, 1, 2], texture: texture(64, 64, 1)))
        let one = try XCTUnwrap(scene(triangle, [0, 1, 2]))
        for (size, scale) in [(CGSize.zero, 1), (CGSize(width: 10, height: 0), 1), (CGSize(width: 1e9, height: 1e9), 2), (CGSize(width: CGFloat.nan, height: 10), 1)] as [(CGSize, CGFloat)] {
            XCTAssertNil(one.picture(radius: 1, [:], size: size, scale: scale))
        }
    }
}
