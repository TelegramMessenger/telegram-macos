import XCTest
import LoomCore
import LoomUI
import InputDataUI
import PlatformServices
@testable import SceneEffects

final class CustomReactionEffectTests: XCTestCase {
    func testStickerParticlesCreateIndependentLayersAtTheirRequestedSizes() throws {
        var sizes: [CGSize] = []
        let content = LayerContent { size in
            sizes.append(size)
            return SimpleLayer()
        }
        let host = ParticleStage()
        let inline = Hosts.current.sizedLayer(content)
        XCTAssertTrue(sizes.isEmpty)
        let expected = [CGSize(width: 16, height: 16), CGSize(width: 20, height: 20)]
        for size in expected { ParticleStage.fill(host.add(size: size, position: .zero), with: content, size: size) }
        XCTAssertEqual(sizes, expected)
        let sprites = try XCTUnwrap(host.layer.sublayers)
        XCTAssertEqual(sprites.count, 2)
        XCTAssertTrue(sprites.allSatisfy { $0.sublayers?.count == 1 })
        XCTAssertTrue(inline.layer.sublayers?.isEmpty ?? true)
    }

    func testSpritesFollowEveryOpacityChange() throws {
        let host = ParticleStage(), sprite = host.add(size: CGSize(width: 8, height: 8), position: .zero)
        for opacity in [1, 0.4, 0.4, 0, 1] as [Float] {
            host.move(0, position: CGPoint(x: 3, y: 4), rotation: 0, scale: 0.5, opacity: opacity)
            XCTAssertEqual(sprite.opacity, opacity)
            XCTAssertEqual(sprite.position, CGPoint(x: 3, y: 4))
            XCTAssertEqual(sprite.stageTransform, .init(scaleX: 0.5, y: 0.5))
        }
        host.move(0, position: .zero, rotation: .pi / 2, scale: 0.5, opacity: 1)
        XCTAssertEqual(sprite.stageTransform.b, 1, accuracy: 0.0001)
    }

    func testBurstKeyframesMatchTheFormerCoreAnimationPattern() throws {
        for mirrored in [false, true] {
            let frame = CGRect(x: 0, y: 0, width: 160, height: 160)
            let view = try makeView(frame, reaction: CustomReactionEffect.reaction(.inlinePattern(mirrored: mirrored)))
            let start = PlatformClock.now
            view.handleTaking("start", [.bool(false), .double(start), .string("k")])
            view.handleTaking("patternFrame", [.string("k"), .string("load")])
            view.updateNow()

            let unit = min(frame.width, frame.height) * 0.72 / 512
            let side = floor(500 * unit * 0.25)
            let direction: CGFloat = mirrored ? -1 : 1
            let count = Int(ceil(ReactionBurstPattern.duration * 120)) + 1
            for copy in 0 ..< ReactionBurstPattern.copyCount {
                let id = "copy-\(copy)", placed = view.absoluteFrame(try XCTUnwrap(view.element(withId: id)))
                XCTAssertEqual(placed.size, CGSize(width: side, height: side))
                XCTAssertEqual(placed.midX, frame.midX, accuracy: 0.5)
                XCTAssertEqual(placed.midY, frame.midY, accuracy: 0.5)
                XCTAssertEqual(try view.stageOpacity(id), 0)
                func values(_ name: String) throws -> [Double] {
                    let track = try view.stageTrack(name, of: id)
                    XCTAssertEqual(track.duration, ReactionBurstPattern.duration, accuracy: 1e-9)
                    XCTAssertEqual(track.start, start, accuracy: 1e-6)
                    XCTAssertNil(track.times)
                    XCTAssertEqual(track.values.count, count)
                    return track.values
                }
                let x = try values("x"), y = try values("y"), scaleX = try values("scaleX"), scaleY = try values("scaleY"), opacity = try values("opacity")
                for index in 0 ..< count {
                    let sample = ReactionBurstPattern.sample(copy: copy, frame: ReactionBurstPattern.frameCount * CGFloat(index) / CGFloat(count - 1))
                    XCTAssertEqual(x[index], Double(sample.position.x * unit * direction), accuracy: 1e-6)
                    XCTAssertEqual(y[index], Double(-sample.position.y * unit), accuracy: 1e-6)
                    XCTAssertEqual(scaleX[index], Double(sample.scale.width / 0.25 * direction), accuracy: 1e-6)
                    XCTAssertEqual(scaleY[index], Double(sample.scale.height / 0.25), accuracy: 1e-6)
                    XCTAssertEqual(opacity[index], Double(sample.opacity), accuracy: 1e-6)
                }
            }
            XCTAssertNil(view.element(withId: "strike"))
        }
    }

    private func makeView(_ frame: CGRect, reaction: Value) throws -> any LoomPageView {
        let document = try CustomReactionEffect.source.bundledDocument()
        return LoomPlatformView.openPage(document: document, initialState: ["width": .int(Int(frame.width)), "height": .int(Int(frame.height)), "reaction": reaction], frame: frame, layers: { _ in nil }, trust: .app)
    }

    private func formerSpringProgress(_ time: Double) -> Double {
        let mass = 3.0, stiffness = 1000.0, damping = 500.0
        let half = damping / (2 * mass)
        let root = (half * half - stiffness / mass).squareRoot()
        let slow = half - root, fast = half + root
        return 1 - (fast * exp(-slow * time) - slow * exp(-fast * time)) / (fast - slow)
    }

    func testPlacedBurstCentresOnItsBox() throws {
        let view = try makeView(CGRect(x: 0, y: 0, width: 400, height: 300), reaction: CustomReactionEffect.reaction(.inlinePattern(mirrored: false)))
        let box = CGRect(x: 37, y: 51, width: 160, height: 120)
        view.handleTaking("place", [.double(Double(box.minX)), .double(Double(box.minY)), .double(Double(box.width)), .double(Double(box.height))])
        view.handleTaking("start", [.bool(true), .double(PlatformClock.now), .string("k")])
        view.handleTaking("patternFrame", [.string("k"), .string("load")])
        view.updateNow()
        let unit = min(box.width, box.height) * 0.72 / 512
        let side = floor(500 * unit * 0.25)
        for copy in 0 ..< ReactionBurstPattern.copyCount {
            let placed = try view.stageFrame("copy-\(copy)")
            XCTAssertEqual(placed.width, side, accuracy: 1e-6)
            XCTAssertEqual(placed.height, side, accuracy: 1e-6)
            XCTAssertEqual(placed.midX, box.midX, accuracy: 0.5)
            XCTAssertEqual(placed.midY, box.midY, accuracy: 0.5)
        }
        let lottie = try view.stageFrame("lottie")
        XCTAssertEqual(lottie.size, CGSize(width: 80, height: 60))
        XCTAssertEqual(lottie.midX, box.midX, accuracy: 0.5)
        XCTAssertEqual(lottie.midY, box.midY, accuracy: 0.5)
    }

    func testBuiltinAnimationFillsItsBoxLikeTheFormerPlayerFrame() throws {
        let view = try makeView(CGRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        view.handleTaking("place", [.double(12), .double(-30), .double(120), .double(90)])
        view.updateNow()
        XCTAssertEqual(try view.stageFrame("lottie"), CGRect(x: 12, y: -30, width: 120, height: 90))
        XCTAssertNil(view.element(withId: "strike"))
        XCTAssertNil(view.element(withId: "copy-0"))
        view.handleTaking("place", [.double(40), .double(25), .double(120), .double(90)])
        view.updateNow()
        XCTAssertEqual(try view.stageFrame("lottie"), CGRect(x: 40, y: 25, width: 120, height: 90))
        XCTAssertFalse(try view.stageMoves("box"))
    }

    func testSpringZoomFollowsAndHoldsTheFormerSpringAnimation() throws {
        let view = try makeView(CGRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        view.handleTaking("place", [.double(20), .double(10), .double(120), .double(120)])
        let start = PlatformClock.now
        let from = 0.2, to = 1.0, duration = 0.35
        view.handleTaking("zoom", [.double(from), .double(to), .double(duration), .bool(true), .double(start), .int(1)])
        view.updateNow()
        let track = try view.stageTrack("scale", of: "content"), values = track.values
        let count = Int(ceil(duration * 240))
        XCTAssertEqual(values.count, count + 1)
        XCTAssertEqual(track.duration, duration, accuracy: 1e-9)
        XCTAssertEqual(track.start, start, accuracy: 1e-6)
        XCTAssertEqual(track.curve, "linear")
        for (index, value) in values.enumerated() {
            let physics = 0.5 * Double(index) / Double(count)
            XCTAssertEqual(value, from + (to - from) * formerSpringProgress(physics), accuracy: 1e-9)
        }
        let held = from + (to - from) * formerSpringProgress(0.5)
        XCTAssertEqual(held, 0.7057, accuracy: 1e-3)
        XCTAssertEqual(try view.stageScale("content"), held, accuracy: 1e-6)
        XCTAssertEqual(try view.stageFrame("box"), CGRect(x: 20, y: 10, width: 120, height: 120))
        let content = try view.stageFrame("content")
        XCTAssertEqual(content.midX, 80, accuracy: 1e-6)
        XCTAssertEqual(content.midY, 70, accuracy: 1e-6)
        XCTAssertEqual(content.width, 120 * held, accuracy: 1e-6)
    }

    func testCollapseZoomEasesInOutLikeTheFormerBasicAnimation() throws {
        let view = try makeView(CGRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        let start = PlatformClock.now
        view.handleTaking("zoom", [.double(1), .double(0.3), .double(0.25), .bool(false), .double(start), .int(2)])
        view.updateNow()
        let track = try view.stageTrack("scale", of: "content")
        XCTAssertEqual(track.values, [1, 0.3])
        XCTAssertEqual(track.curve, "easeInOut")
        XCTAssertEqual(track.duration, 0.25, accuracy: 1e-9)
        XCTAssertEqual(track.start, start, accuracy: 1e-6)
        XCTAssertEqual(try view.stageScale("content"), 0.3, accuracy: 1e-6)

        let zoomed = expectation(description: "zoomed")
        view.onEmit = { name, values in
            if name == "zoomed", values.first?.asInt == 2 {
                zoomed.fulfill()
            }
        }
        wait(for: [zoomed], timeout: 3)
    }
}
