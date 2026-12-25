#if !os(macOS)
import Foundation
import LoomCore
import LoomNavigation
import LoomUI
import XCTest
@testable import LottiePlayer

final class LottiePlayerViewScaleTests: XCTestCase {
    private var window: LoomViewWindow?
    private var view: LottiePlayerView?

    override func tearDown() {
        view?.removeFromSuperview()
        (view, window) = (nil, nil)
        makeLottieRenderer = nil
        super.tearDown()
    }

    private func animation(scale: Int) -> LottieAnimation {
        LottieAnimation(compressed: Data("not parsed in the app".utf8), key: .init(key: .bundle("view-scale-\(UUID().uuidString)"), size: CGSize(width: 40, height: 40), backingScale: scale), cachePurpose: .none)
    }

    private func enter(a factor: CGFloat, with scale: Int) throws -> Int? {
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100))
        window.backingScaleFactor = factor
        let view = LottiePlayerView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        view.player.set(animation(scale: scale))
        window.root.addSubview(view)
        (self.window, self.view) = (window, view)
        return view.player.animation?.backingScale
    }

    func testAViewThatEntersAWindowOfAFractionalScaleRoundsUp() throws {
        XCTAssertEqual(try enter(a: 1.25, with: 1), 2)
    }

    func testAViewThatEntersAWindowOfAWholeScaleTakesIt() throws {
        XCTAssertEqual(try enter(a: 3, with: 1), 3)
    }

    func testAViewThatEntersAWindowOfOneKeepsItsFrames() throws {
        XCTAssertEqual(try enter(a: 1, with: 1), 1)
    }
}
#endif
