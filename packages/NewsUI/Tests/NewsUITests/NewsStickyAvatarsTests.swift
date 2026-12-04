import XCTest
@testable import NewsUI

final class NewsStickyAvatarsTests: XCTestCase {
    private typealias Row = NewsStickyAvatars.Row<Int>

    private func row(_ id: Int, _ top: CGFloat, _ height: CGFloat, gallery: (top: CGFloat, height: CGFloat, offset: CGFloat)? = nil) -> Row {
        Row(id: id, top: top, height: height, galleryTop: top + (gallery?.top ?? 0), galleryHeight: gallery?.height ?? 0, galleryOffset: gallery?.offset ?? 0)
    }

    func testTheFirstPostDrawsTheAvatarUntilTheViewportReachesIt() {
        let run = [row(1, 100, 200), row(2, 300, 300), row(3, 600, 100)]
        let atTop = NewsStickyAvatars.place(runs: [run], viewportTop: 100, viewportInset: 50)
        XCTAssertEqual(atTop.rows[1], NewsStickyAvatars.RowAvatar(mode: .own, x: 0))
        XCTAssertEqual(atTop.rows[2]?.mode, .hidden)
        XCTAssertEqual(atTop.rows[3]?.mode, .hidden)
        XCTAssertTrue(atTop.pinned.isEmpty)
    }

    func testTheAvatarSticksUnderTheInsetWhileTheRunScrolls() {
        let run = [row(1, 100, 200), row(2, 300, 300), row(3, 600, 100)]
        let pinned = NewsStickyAvatars.place(runs: [run], viewportTop: 101, viewportInset: 50)
        XCTAssertEqual(pinned.rows[1]?.mode, .hidden)
        XCTAssertEqual(pinned.pinned, [NewsStickyAvatars.Pinned(id: 1, owner: 1, x: 0, y: 62)])
        let beforeEnd = NewsStickyAvatars.place(runs: [run], viewportTop: 639, viewportInset: 50)
        XCTAssertEqual(beforeEnd.pinned.count, 1)
    }

    func testTheLastPostCarriesTheAvatarOutOfTheRun() {
        let run = [row(1, 100, 200), row(2, 300, 300), row(3, 600, 100)]
        let ended = NewsStickyAvatars.place(runs: [run], viewportTop: 640, viewportInset: 50)
        XCTAssertEqual(ended.rows[3]?.mode, .end)
        XCTAssertEqual(ended.rows[1]?.mode, .hidden)
        XCTAssertTrue(ended.pinned.isEmpty)
    }

    func testThePinnedAvatarNamesTheRowUnderIt() {
        let run = [row(1, 0, 200), row(2, 200, 300)]
        let pinned = NewsStickyAvatars.place(runs: [run], viewportTop: 250, viewportInset: 0)
        XCTAssertEqual(pinned.pinned, [NewsStickyAvatars.Pinned(id: 1, owner: 2, x: 0, y: 12)])
    }

    func testEachRunHasItsOwnAvatar() {
        let first = [row(1, 0, 200)]
        let second = [row(2, 200, 200)]
        let placement = NewsStickyAvatars.place(runs: [first, second], viewportTop: 150, viewportInset: 0)
        XCTAssertEqual(placement.rows[1]?.mode, .end)
        XCTAssertEqual(placement.rows[2]?.mode, .own)
    }

    func testAScrolledGalleryUnderTheAvatarShiftsItLeftUpToSixtyPoints() {
        let shifted = NewsStickyAvatars.place(runs: [[row(1, 0, 400, gallery: (150, 270, 30))]], viewportTop: 140, viewportInset: 0)
        XCTAssertEqual(shifted.pinned, [NewsStickyAvatars.Pinned(id: 1, owner: 1, x: -30, y: 12)])
        let limited = NewsStickyAvatars.place(runs: [[row(1, 0, 400, gallery: (150, 270, 200))]], viewportTop: 140, viewportInset: 0)
        XCTAssertEqual(limited.pinned.first?.x, -60)
        let clear = NewsStickyAvatars.place(runs: [[row(1, 0, 400, gallery: (150, 270, 200))]], viewportTop: 0, viewportInset: 0)
        XCTAssertEqual(clear.rows[1], NewsStickyAvatars.RowAvatar(mode: .own, x: 0))
    }
}
