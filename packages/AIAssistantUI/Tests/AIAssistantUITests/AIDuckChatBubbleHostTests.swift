import XCTest
import AppKit
import LoomCore
import LoomUI
import InputDataUI
@testable import AIAssistantUI

private final class ScaledWindow: NSWindow {
    var scale: CGFloat = 1
    override var backingScaleFactor: CGFloat { scale }
}

final class AIDuckChatBubbleHostTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 260, height: 220)
    private let duck = CGPoint(x: 150, y: 110)

    private func makeHost(_ frame: CGRect? = nil) throws -> AIDuckChatBubbleHost {
        AIFloatingTestTheme.installIfNeeded()
        let bubble = AIFloatingBubbleView()
        bubble.install(environment: LoomUIEnvironment(overrideTrust: .app) { LoomUIContext(theme: .light, localize: { $0 }) }, account: nil, images: nil)
        let host = AIDuckChatBubbleHost(document: try XCTUnwrap(bubble.content).runtime.document, theme: .light, trust: .app, frame: frame ?? bounds)
        XCTAssertTrue(host.view.handle("showChat", [.double(1)]))
        return host
    }

    private func picture(_ gray: CGFloat) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try XCTUnwrap(context.makeImage())
    }

    private func sample(count: Int) -> AIDuckChatBubbleFrame {
        let nodes = (0 ..< 40).flatMap { index -> [Double] in
            let angle = Double(index) / 40 * 2 * .pi
            return [60 + 50 * cos(angle), 60 + 50 * sin(angle)]
        }
        return AIDuckChatBubbleFrame(nodes: nodes, x: 60, y: 60, radius: 50, opacity: 1, thinning: 0, turn: 0, light: 1, core: [60, 60, 0],
                                     members: [.init(id: "7", image: "", x: 60, y: 75, scale: 2, angle: 0, opacity: 1, more: count)], drops: nil)
    }

    private func pixels(_ view: LoomView, scale: CGFloat, background: Double) throws -> [[(red: Double, blue: Double)]] {
        let image = try XCTUnwrap(LoomLayerSnapshot.image(of: try XCTUnwrap(view.layer), native: (scale, CGColorSpaceCreateDeviceRGB())))
        let data = try XCTUnwrap(image.dataProvider?.data as Data?), side = image.height
        return (0 ..< side).map { y in (0 ..< side).map { x in
            let start = (side - 1 - y) * image.bytesPerRow + x * 4, rest = background * Double(255 - data[start + 3])
            return (Double(data[start + 2]) + rest, Double(data[start]) + rest)
        } }
    }

    func testHiddenCountsAreCenteredInBothThemesAndScalesAndNeverStale() throws {
        let square = CGRect(x: 0, y: 0, width: 120, height: 120)
        var shapes: [String: Set<[Int]>] = [:]
        for (night, scale) in [(false, CGFloat(1)), (false, 2), (true, 1), (true, 2)] {
            let window = ScaledWindow(contentRect: square, styleMask: .borderless, backing: .buffered, defer: true)
            window.scale = scale
            let host = try makeHost(square)
            window.contentView?.wantsLayer = true
            window.contentView?.addSubview(host.view)
            window.contentView?.layoutSubtreeIfNeeded()
            host.view.viewDidChangeBackingProperties()
            for count in [99, 0, 1, 9, 10, 99] {
                XCTAssertTrue(host.view.handle("drawSoap", [sample(count: count).loomValue]))
                XCTAssertEqual(host.view.element(id: "more")?.style.text, count == 0 ? nil : "+\(count)")
                let shot = try pixels(host.view, scale: scale, background: night ? 0.1 : 1), size = Double(scale)
                let name = "\(count) night=\(night) scale=\(scale)"
                var xs: [Double] = [], ys: [Double] = [], tint = 0
                for (y, row) in shot.enumerated() where abs((Double(y) + 0.5) / size - 75) < 10 {
                    for (x, color) in row.enumerated() where abs((Double(x) + 0.5) / size - 60) < 23 {
                        if color.red > 200, color.blue > 200 {
                            xs.append((Double(x) + 0.5) / size)
                            ys.append((Double(y) + 0.5) / size)
                        } else if color.red < 120, color.blue > 170 {
                            tint += 1
                        }
                    }
                }
                guard count > 0 else {
                    XCTAssertEqual(tint, 0, name)
                    continue
                }
                XCTAssertGreaterThan(tint, Int(450 * scale * scale), name)
                let left = try XCTUnwrap(xs.min(), name), right = try XCTUnwrap(xs.max(), name)
                XCTAssertEqual((left + right) / 2, 60, accuracy: 1.5, name)
                XCTAssertEqual((try XCTUnwrap(ys.min()) + XCTUnwrap(ys.max())) / 2, 75, accuracy: 1.5, name)
                shapes["\(night) \(scale)", default: []].insert([xs.count, Int((right - left) * size)])
            }
        }
        XCTAssertEqual(shapes.values.map(\.count), [4, 4, 4, 4])
    }

    func testMembersKeepTheirElementsAndPicturesWhileTheyMove() throws {
        let host = try makeHost()
        host.setImage(try picture(0.2), for: 1)
        XCTAssertEqual(host.configure(key: [1, 2], duckCenter: duck, duckRadius: 26, busy: false, tint: "#5C85C7"), [1, 2])
        let first = try XCTUnwrap(host.view.element(id: "member-1"))
        let name = host.view.element(id: "picture")?.style.image
        for _ in 0 ..< 120 {
            host.motion.advance(1.0 / 120)
            host.publish()
        }
        XCTAssertTrue(host.view.element(id: "member-1") === first)
        XCTAssertEqual(host.view.element(id: "picture")?.style.image, name)
        host.setImage(try picture(0.8), for: 1)
        XCTAssertNotEqual(host.view.element(id: "picture")?.style.image, name)
        XCTAssertEqual(host.configure(key: [1, 2, 3, 4, 5], duckCenter: duck, duckRadius: 26, busy: false, tint: "#5C85C7"), [1, 2, AIDuckChatBubbleMotion.overflowId])
        XCTAssertEqual(host.view.element(id: "more")?.style.text, "+3")
        _ = host.configure(key: [1, 2], duckCenter: duck, duckRadius: 26, busy: false, tint: "#5C85C7")
        XCTAssertEqual(host.view.element(id: "more")?.style.text, "+3")
        for _ in 0 ..< 120 { host.motion.advance(1.0 / 120) }
        host.publish()
        XCTAssertNil(host.view.element(id: "more"))
        _ = host.configure(key: Array(1 ... 12), duckCenter: duck, duckRadius: 26, busy: false, tint: "#5C85C7")
        XCTAssertEqual(host.view.element(id: "more")?.style.text, "+10")
    }

    func testTheDocumentFlipsTheSimulationAndHitsFollowTheMembrane() throws {
        let host = try makeHost()
        let parent = NSView(frame: bounds)
        parent.addSubview(host.view)
        _ = host.configure(key: [1], duckCenter: duck, duckRadius: 26, busy: false, tint: "#5C85C7")
        let physics = try XCTUnwrap(host.motion.physics)
        let frame = try XCTUnwrap(host.motion.frame(height: bounds.height) { _ in "" })
        XCTAssertEqual(frame.y, Double(bounds.height - physics.projected.y), accuracy: 1e-9)
        for (index, node) in physics.nodes.enumerated() {
            XCTAssertEqual(frame.nodes[index * 2], Double(node.position.x), accuracy: 1e-9)
            XCTAssertEqual(frame.nodes[index * 2 + 1], Double(bounds.height - node.position.y), accuracy: 1e-9)
        }
        XCTAssertTrue(parent.hitTest(physics.projected) === host.view)
        XCTAssertTrue(parent.hitTest(CGPoint(x: physics.projected.x, y: physics.projected.y + physics.radius * 1.5)) === parent)
        host.passesThrough = { true }
        XCTAssertTrue(parent.hitTest(physics.projected) === parent)
    }

    func testTheMotionIsCalmOnlyWithoutMorphFlightsOrDroplets() throws {
        let motion = AIDuckChatBubbleMotion()
        XCTAssertFalse(motion.isCalm)
        motion.configure(members: [1, 2], duckCenter: duck, duckRadius: 26, bounds: bounds, busy: false)
        for _ in 0 ..< 240 { motion.advance(1.0 / 120) }
        XCTAssertTrue(motion.isCalm)
        let head = CGRect(x: 20, y: 170, width: 80, height: 30)
        motion.morphMembrane(opening: true, capsule: { head }, fallback: head, duration: 0.4, now: 0)
        XCTAssertFalse(motion.isCalm)
        motion.popMembrane()
        let popped = try XCTUnwrap(motion.frame(height: 220) { _ in "" })
        XCTAssertEqual(popped.drops?.edge.count, 9)
        XCTAssertEqual(popped.drops?.burst, true)
        XCTAssertEqual(popped.opacity, 0)
        motion.clearFlights()
        XCTAssertTrue(motion.isCalm)
        var landed = 0
        motion.fly(1, from: head, to: { head }, fallback: .zero, duration: 0.3, delay: 0, holds: true, now: 0) { landed += 1 }
        XCTAssertFalse(motion.isCalm)
        for step in 1 ... 60 { motion.advanceFlights(Double(step) / 120) }
        XCTAssertEqual(landed, 1)
        let resting = try XCTUnwrap(motion.avatarFrames()[1])
        XCTAssertEqual(resting.midX, head.midX, accuracy: 1e-6)
        XCTAssertEqual(resting.midY, head.midY, accuracy: 1e-6)
    }

    func testRepeatedAttachAndDetachReleasesTheBubble() throws {
        weak var released: AIDuckChatBubbleHost?
        weak var view: LoomView?
        let parent = NSView(frame: bounds)
        for round in 0 ..< 4 {
            try autoreleasepool {
                let host = try makeHost()
                (released, view) = (host, host.view)
                host.passesThrough = { false }
                host.view.onHostPrimaryPointer = { _, _ in true }
                parent.addSubview(host.view)
                _ = host.configure(key: [1, 2, 3, 4, 5], duckCenter: duck, duckRadius: 26, busy: round % 2 == 0, tint: "#5C85C7")
                for id in host.motion.members {
                    host.motion.fly(id, from: bounds, to: { .zero }, fallback: .zero, duration: 0.3, delay: 0, holds: true, now: 0, completion: nil)
                }
                host.publish()
                host.motion.clearFlights()
                host.view.removeFromSuperview()
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            XCTAssertNil(released, "round \(round)")
            XCTAssertNil(view, "round \(round)")
            XCTAssertTrue(parent.subviews.isEmpty)
        }
    }
}
