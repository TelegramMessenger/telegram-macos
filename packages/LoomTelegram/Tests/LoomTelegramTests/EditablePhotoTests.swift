import CoreGraphics
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class EditablePhotoTests: XCTestCase {
    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func layout(progress: Value = .null, upload: String = "", radius: Int = -1) throws -> LoomRuntime {
        let source = """
        state progress = nil
        state upload = ""
        state radius = -1
        VStack(spacing: 0, alignment: .leading) {
            EditablePhoto(image: "peer:1", size: 90, radius: radius, progress: progress, upload: upload, label: "Photo")
        }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let rt = LoomRuntime(document: doc, initialState: ["progress": progress, "upload": .string(upload), "radius": .int(radius)])
        _ = rt.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(rt.root, in: CGSize(width: 300, height: 300))
        return rt
    }

    private func absolute(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.parent
        while let x = p { r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY); p = x.parent }
        return r
    }

    private func all(_ rt: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        rt.root.forEachDescendant { if match($0) { out.append($0) } }
        return out
    }

    private func overlay(_ rt: LoomRuntime) throws -> Element {
        let o = try XCTUnwrap(all(rt) { $0.style.onTap != nil }.first)
        XCTAssertEqual(o.style.id, "photo")
        return o
    }

    func testIdleShowsTheAvatarUnderTheDimmedCameraOverlay() throws {
        let rt = try layout()
        let avatar = try XCTUnwrap(all(rt) { $0.kind == .image && $0.style.image == "peer:1" }.first)
        XCTAssertEqual(absolute(avatar).size, CGSize(width: 90, height: 90))
        let o = try overlay(rt)
        XCTAssertEqual(absolute(o), absolute(avatar))
        XCTAssertEqual(o.style.cornerRadius, 45)
        XCTAssertEqual(o.style.pressOpacity, 0.8, accuracy: 0.001)
        XCTAssertEqual(o.style.accessibilityLabel, "Photo")
        let camera = try XCTUnwrap(all(rt) { $0.kind == .image && $0.style.image == "icon.profileEditPhoto" }.first)
        XCTAssertEqual(camera.style.opacity, 1)
        XCTAssertTrue(all(rt) { $0.kind == .radialProgress }.isEmpty)
        XCTAssertEqual(all(rt) { $0.kind == .rect }.first?.style.background, ColorRef(string: "#00000099"))
    }

    func testUploadingFadesTheCameraAndCentresTheFortyPointRing() throws {
        let rt = try layout(progress: .double(0.4), upload: "picked:7", radius: 30)
        let o = try overlay(rt)
        XCTAssertEqual(o.style.cornerRadius, 30)
        XCTAssertEqual(o.style.pressOpacity, 1, accuracy: 0.001)
        let camera = try XCTUnwrap(all(rt) { $0.kind == .image && $0.style.image == "icon.profileEditPhoto" }.first)
        XCTAssertEqual(camera.style.opacity, 0)
        let ring = try XCTUnwrap(all(rt) { $0.kind == .radialProgress }.first)
        let avatar = try XCTUnwrap(all(rt) { $0.kind == .image && $0.style.image == "peer:1" }.first)
        let origin = absolute(avatar).origin
        XCTAssertEqual(absolute(ring).offsetBy(dx: -origin.x, dy: -origin.y), CGRect(x: 25, y: 25, width: 40, height: 40))
        let upload = try XCTUnwrap(all(rt) { $0.kind == .image && $0.style.image == "picked:7" }.first)
        XCTAssertEqual(absolute(upload).size, CGSize(width: 90, height: 90))
        let order = all(rt) { $0.kind == .image || $0.kind == .rect || $0.kind == .radialProgress }.map { $0.kind == .rect ? "overlay" : ($0.kind == .radialProgress ? "ring" : $0.style.image) }
        XCTAssertEqual(order, ["peer:1", "picked:7", "overlay", "icon.profileEditPhoto", "ring"])
    }

    func testTapEmitsOpenWithTheIdInBothStates() throws {
        for progress in [Value.null, .double(0.5)] {
            let rt = try layout(progress: progress)
            let sink = Sink()
            rt.delegate = sink
            let o = try overlay(rt)
            rt.perform(action: try XCTUnwrap(o.style.onTap), on: o)
            XCTAssertEqual(sink.emitted.first?.0, "open")
            XCTAssertEqual(sink.emitted.first?.1, [.string("photo")])
        }
    }
}
