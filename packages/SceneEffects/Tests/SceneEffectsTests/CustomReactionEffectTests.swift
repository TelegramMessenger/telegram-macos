import XCTest
import QuartzCore
import LoomCore
import LoomUI
import InputDataUI
import AppKit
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
            XCTAssertEqual(sprite.affineTransform(), CGAffineTransform(scaleX: 0.5, y: 0.5))
        }
        host.move(0, position: .zero, rotation: .pi / 2, scale: 0.5, opacity: 1)
        XCTAssertEqual(sprite.affineTransform().b, 1, accuracy: 0.0001)
    }

    func testBurstKeyframesMatchTheFormerCoreAnimationPattern() throws {
        for mirrored in [false, true] {
            let frame = NSRect(x: 0, y: 0, width: 160, height: 160)
            let document = try CustomReactionEffect.source.bundledDocument()
            let view = LoomView(document: document, initialState: ["width": .int(Int(frame.width)), "height": .int(Int(frame.height)), "reaction": CustomReactionEffect.reaction(.inlinePattern(mirrored: mirrored))], frame: frame, layers: { _ in nil }, trust: .app)
            let start = CACurrentMediaTime()
            view.handle("start", [.bool(false), .double(start)])
            view.updateNow()

            let unit = min(frame.width, frame.height) * 0.72 / 512
            let side = floor(500 * unit * 0.25)
            let direction: CGFloat = mirrored ? -1 : 1
            let count = Int(ceil(ReactionBurstPattern.duration * 120)) + 1
            for copy in 0 ..< ReactionBurstPattern.copyCount {
                let element = try XCTUnwrap(view.element(id: "copy-\(copy)"))
                let layer = try XCTUnwrap(element.renderObject as? CALayer)
                let placed = view.absoluteFrame(element)
                XCTAssertEqual(placed.size, CGSize(width: side, height: side))
                XCTAssertEqual(placed.midX, frame.midX, accuracy: 0.5)
                XCTAssertEqual(placed.midY, frame.midY, accuracy: 0.5)
                XCTAssertEqual(layer.opacity, 0)
                func values(_ track: String) throws -> [Double] {
                    let animation = try XCTUnwrap(layer.animation(forKey: "loom.kf." + track) as? CAKeyframeAnimation, track)
                    XCTAssertEqual(animation.duration, ReactionBurstPattern.duration, accuracy: 1e-9)
                    XCTAssertEqual(animation.beginTime, layer.convertTime(start, from: nil), accuracy: 1e-6)
                    XCTAssertNil(animation.keyTimes)
                    XCTAssertEqual(animation.values?.count, count)
                    return (animation.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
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
            XCTAssertNil(view.element(id: "strike"))
        }
    }

    private func makeView(_ frame: NSRect, reaction: Value) throws -> LoomView {
        let document = try CustomReactionEffect.source.bundledDocument()
        return LoomView(document: document, initialState: ["width": .int(Int(frame.width)), "height": .int(Int(frame.height)), "reaction": reaction], frame: frame, layers: { _ in nil }, trust: .app)
    }

    private func visualFrame(_ view: LoomView, _ id: String) throws -> CGRect {
        let layer = try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer, id)
        return layer.convert(layer.bounds, to: try XCTUnwrap(view.layer))
    }

    private func formerSpringProgress(_ time: Double) -> Double {
        let mass = 3.0, stiffness = 1000.0, damping = 500.0
        let half = damping / (2 * mass)
        let root = (half * half - stiffness / mass).squareRoot()
        let slow = half - root, fast = half + root
        return 1 - (fast * exp(-slow * time) - slow * exp(-fast * time)) / (fast - slow)
    }

    func testPlacedBurstCentresOnItsBox() throws {
        let view = try makeView(NSRect(x: 0, y: 0, width: 400, height: 300), reaction: CustomReactionEffect.reaction(.inlinePattern(mirrored: false)))
        let box = CGRect(x: 37, y: 51, width: 160, height: 120)
        view.handle("place", [.double(Double(box.minX)), .double(Double(box.minY)), .double(Double(box.width)), .double(Double(box.height))])
        view.handle("start", [.bool(true), .double(CACurrentMediaTime())])
        view.updateNow()
        let unit = min(box.width, box.height) * 0.72 / 512
        let side = floor(500 * unit * 0.25)
        for copy in 0 ..< ReactionBurstPattern.copyCount {
            let placed = try visualFrame(view, "copy-\(copy)")
            XCTAssertEqual(placed.width, side, accuracy: 1e-6)
            XCTAssertEqual(placed.height, side, accuracy: 1e-6)
            XCTAssertEqual(placed.midX, box.midX, accuracy: 0.5)
            XCTAssertEqual(placed.midY, box.midY, accuracy: 0.5)
        }
        let lottie = try visualFrame(view, "lottie")
        XCTAssertEqual(lottie.size, CGSize(width: 80, height: 60))
        XCTAssertEqual(lottie.midX, box.midX, accuracy: 0.5)
        XCTAssertEqual(lottie.midY, box.midY, accuracy: 0.5)
    }

    func testBuiltinAnimationFillsItsBoxLikeTheFormerPlayerFrame() throws {
        let view = try makeView(NSRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        view.handle("place", [.double(12), .double(-30), .double(120), .double(90)])
        view.updateNow()
        XCTAssertEqual(try visualFrame(view, "lottie"), CGRect(x: 12, y: -30, width: 120, height: 90))
        XCTAssertNil(view.element(id: "strike"))
        XCTAssertNil(view.element(id: "copy-0"))
        view.handle("place", [.double(40), .double(25), .double(120), .double(90)])
        view.updateNow()
        XCTAssertEqual(try visualFrame(view, "lottie"), CGRect(x: 40, y: 25, width: 120, height: 90))
        XCTAssertNil(try XCTUnwrap(view.element(id: "box")?.renderObject as? CALayer).animationKeys())
    }

    func testSpringZoomFollowsAndHoldsTheFormerSpringAnimation() throws {
        let view = try makeView(NSRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        view.handle("place", [.double(20), .double(10), .double(120), .double(120)])
        let start = CACurrentMediaTime()
        let from = 0.2, to = 1.0, duration = 0.35
        view.handle("zoom", [.double(from), .double(to), .double(duration), .bool(true), .double(start), .int(1)])
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "content")?.renderObject as? CALayer)
        let animation = try XCTUnwrap(layer.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)
        let values = (animation.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        let count = Int(ceil(duration * 240))
        XCTAssertEqual(values.count, count + 1)
        XCTAssertEqual(animation.duration, duration, accuracy: 1e-9)
        XCTAssertEqual(animation.beginTime, layer.convertTime(start, from: nil), accuracy: 1e-6)
        XCTAssertEqual(animation.timingFunctions?.first, CAMediaTimingFunction(name: .linear))
        for (index, value) in values.enumerated() {
            let physics = 0.5 * Double(index) / Double(count)
            XCTAssertEqual(value, from + (to - from) * formerSpringProgress(physics), accuracy: 1e-9)
        }
        let held = from + (to - from) * formerSpringProgress(0.5)
        XCTAssertEqual(held, 0.7057, accuracy: 1e-3)
        XCTAssertEqual((layer.value(forKeyPath: "transform.scale.x") as? NSNumber)?.doubleValue ?? 0, held, accuracy: 1e-6)
        XCTAssertEqual(try visualFrame(view, "box"), CGRect(x: 20, y: 10, width: 120, height: 120))
        let content = try visualFrame(view, "content")
        XCTAssertEqual(content.midX, 80, accuracy: 1e-6)
        XCTAssertEqual(content.midY, 70, accuracy: 1e-6)
        XCTAssertEqual(content.width, 120 * held, accuracy: 1e-6)
    }

    func testCollapseZoomEasesInOutLikeTheFormerBasicAnimation() throws {
        let view = try makeView(NSRect(x: 0, y: 0, width: 300, height: 200), reaction: CustomReactionEffect.lottieReaction)
        let start = CACurrentMediaTime()
        view.handle("zoom", [.double(1), .double(0.3), .double(0.25), .bool(false), .double(start), .int(2)])
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "content")?.renderObject as? CALayer)
        let animation = try XCTUnwrap(layer.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)
        XCTAssertEqual((animation.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }, [1, 0.3])
        XCTAssertEqual(animation.timingFunctions, [CAMediaTimingFunction(name: .easeInEaseOut)])
        XCTAssertEqual(animation.duration, 0.25, accuracy: 1e-9)
        XCTAssertEqual(animation.beginTime, layer.convertTime(start, from: nil), accuracy: 1e-6)
        XCTAssertEqual((layer.value(forKeyPath: "transform.scale.x") as? NSNumber)?.doubleValue ?? 0, 0.3, accuracy: 1e-6)

        let zoomed = expectation(description: "zoomed")
        view.onEmit = { name, values in
            if name == "zoomed", values.first?.asInt == 2 {
                zoomed.fulfill()
            }
        }
        wait(for: [zoomed], timeout: 3)
    }
}
