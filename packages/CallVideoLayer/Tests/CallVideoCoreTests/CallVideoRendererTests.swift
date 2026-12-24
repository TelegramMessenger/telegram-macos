import XCTest
import PlatformServices
@testable import CallVideoCore

final class CallVideoRendererTests: XCTestCase {
    func testPaddedPlanesAreTurnedAndMirrored() throws {
        let layout = CallVideoFrame.PixelLayout.biPlanar(y: .init(width: 3, height: 2), uv: .init(width: 2, height: 1))
        func render(_ angle: Float, mirror: CallVideoFrame.MirrorDirection = [], strideU: Int = 3, v: [UInt8] = [128, 128]) -> PlatformImage? {
            CallVideoFrame(pixelLayout: layout, rotationAngle: angle, mirrorDirection: mirror)?
                .render(.init(y: [10, 20, 30, 0, 40, 50, 60], strideY: 4, u: [128, 128], strideU: strideU, v: v, strideV: 2))
        }
        func gray(_ order: [Int]) -> Data { Data(order.flatMap { [UInt8($0 * 10 + 1), UInt8($0 * 10 - 1), UInt8($0 * 10 + 1), 255] }) }
        for (turn, order) in [[1, 2, 3, 4, 5, 6], [4, 1, 5, 2, 6, 3], [6, 5, 4, 3, 2, 1], [3, 6, 2, 5, 1, 4]].enumerated() {
            let image = try XCTUnwrap(render(.pi * Float(turn) / 2))
            XCTAssertEqual([image.width, image.height], turn.isMultiple(of: 2) ? [3, 2] : [2, 3])
            XCTAssertEqual(image.pixels?.premultipliedRGBA, gray(order))
        }
        XCTAssertEqual(render(.pi / 2, mirror: .horizontal)?.pixels?.premultipliedRGBA, gray([6, 3, 5, 2, 4, 1]))
        XCTAssertNil(render(.nan))
        XCTAssertNil(render(0, strideU: 1))
        XCTAssertNil(render(0, v: [128]))
        XCTAssertNil(CallVideoFrame(pixelLayout: .bgra(.init(width: 3, height: 2)))?.render(.init(y: [], strideY: 3, u: [], strideU: 2, v: [], strideV: 2)))
    }

    func testStopDuringSynchronousFirstFrame() {
        let subscription = CallVideoSubscription()
        var stops = 0
        var values: [Int] = []
        let needsInitial = subscription.start({ send in
            send(1)
            send(2)
            return { stops += 1 }
        }, receive: { value in
            values.append(value)
            subscription.stop()
        })
        XCTAssertFalse(needsInitial)
        XCTAssertEqual(values, [1])
        subscription.stop()
        XCTAssertEqual(stops, 1)
    }

    func testCancellingOpeningIgnoresReentrantAndLateCompletion() throws {
        var done: (() -> Void)?
        var events: [String] = []
        let transition = try XCTUnwrap(CallWindowTransition.begin(animate: { done = $0 }, cancel: {
            events.append("release")
            done?()
        }, completion: { events.append("attach") }))
        transition.cancel()
        transition.cancel()
        done?()
        XCTAssertEqual(events, ["release"])
    }

    func testWindowOpeningCompletesOnlyOnce() throws {
        var done: (() -> Void)?
        var attached = 0
        let transition = try XCTUnwrap(CallWindowTransition.begin(animate: { done = $0 }, cancel: {
            XCTFail("Cancelled a completed transition")
        }, completion: { attached += 1 }))
        done?()
        done?()
        transition.cancel()
        XCTAssertEqual(attached, 1)
        XCTAssertNil(CallWindowTransition.begin(animate: { $0() }, cancel: {}, completion: { attached += 1 }))
        XCTAssertEqual(attached, 2)
    }

    func testDismissalHidesBeforeCompletionEvenWhenAnimationFinishesEarly() {
        for timing in ["inline", "hiding", "later"] {
            var events: [String] = []
            var finish: (() -> Void)?
            CallWindowTransition.dismiss(animate: { done in
                finish = done
                if timing == "inline" { done() }
            }, follow: { events.append("follow") }, hide: {
                if timing == "hiding" { finish?() }
                events.append("hide")
            }) { events.append("complete") }
            if timing == "later" { XCTAssertEqual(events, ["follow", "hide"]) }
            finish?()
            finish?()
            XCTAssertEqual(events, timing == "inline" ? ["hide", "complete"] : ["follow", "hide", "complete"])
        }
    }
}
