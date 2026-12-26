import Foundation
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import SceneEffects

final class ThemeDissolveCoverTests: XCTestCase {
    func testCoverShowsTheSnapshotAboveTheWindowUntilRevealedThenDissolvesOnTheSameLayerOrFades() throws {
        let (window, contentView) = try dissolveWindow()
        defer { ThemeDissolve.cancel(in: window) }
        let snapshot = try image(window)
        guard let cover = ThemeDissolve.cover(in: window, snapshot: snapshot) else {
            XCTAssertFalse(ThemeDissolve.isAvailable)
            XCTAssertTrue(contentView.subviews.isEmpty)
            return
        }
        let view = try XCTUnwrap(contentView.layer?.sublayers?.last)
        XCTAssertEqual(view.frame, contentView.bounds)
        XCTAssertEqual(view.autoresizingMask, [.layerWidthSizable, .layerHeightSizable])
        XCTAssertTrue(contentView.subviews.isEmpty)
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        XCTAssertTrue(view.superlayer === contentView.layer)

        cover.reveal()
        if ThemeDissolve.cancel(in: window) {
            XCTAssertNil(view.superlayer)
        } else {
            waitUntilRemoved(view)
        }
        cover.reveal()
        XCTAssertNil(view.superlayer)
    }

    func testCoverFadesWhenTheWindowNoLongerMatchesTheSnapshot() throws {
        let (window, contentView) = try dissolveWindow()
        defer { ThemeDissolve.cancel(in: window) }
        guard let cover = ThemeDissolve.cover(in: window, snapshot: try image(window)) else { return XCTAssertFalse(ThemeDissolve.isAvailable) }
        let view = try XCTUnwrap(contentView.layer?.sublayers?.last)
        contentView.setFrameSize(CGSize(width: 32, height: 32))
        #if canImport(AppKit)
        XCTAssertEqual(view.frame, contentView.bounds)
        #endif
        cover.reveal()
        XCTAssertFalse(ThemeDissolve.cancel(in: window))
        waitUntilRemoved(view)
    }

    func testAnUnrevealedCoverLeavesWithItsHandle() throws {
        let (window, contentView) = try dissolveWindow()
        var cover = ThemeDissolve.cover(in: window, snapshot: try image(window))
        XCTAssertEqual(contentView.layer?.sublayers?.count ?? 0, cover == nil ? 0 : 1)
        cover = nil
        XCTAssertNil(contentView.layer?.sublayers?.last)
    }

    #if !canImport(AppKit)
    func testAWindowThatTheProcessorDrawsShowsTheNextPageAtOnce() throws {
        let (window, _) = try dissolveWindow(), input = LoomPortableInput.shared
        for isFlat in [false, true, false] {
            input.reducesTransparency = isFlat
            XCTAssertEqual(ThemeDissolve.cover(in: window, snapshot: try image(window)) == nil, isFlat)
        }
    }
    #endif

    private func waitUntilRemoved(_ view: StageLayer) {
        let deadline = Date(timeIntervalSinceNow: 3)
        while view.superlayer != nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        XCTAssertNil(view.superlayer)
    }

    private func image(_ window: PlatformWindow) throws -> LoomPixelImage {
        let side = Int(16 * window.backingScaleFactor)
        return try dissolveImage(side, side)
    }
}
