import XCTest
@testable import CallVideoCore

final class CallVideoPictureMakerTests: XCTestCase {
    private struct Picture: Equatable {
        let width: Int
        let height: Int
        let first: UInt8
    }

    private var kept: Set<CallVideoPictureSize> = []

    private func source(_ width: Int, _ height: Int, value: UInt8 = 100, turns: Int = 0, mirrored: Bool = false, cut: Int = 0) throws -> CallVideoSource {
        let layout = try XCTUnwrap(CallVideoFrame.I420Layout(width: width, height: height))
        let frame = try XCTUnwrap(CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: turns, deviceTurns: nil, horizontal: mirrored, vertical: false))
        let chroma = layout.chroma.width * layout.chroma.height
        return CallVideoSource(frame: frame, pixels: .init(y: [UInt8](repeating: value, count: width * height - cut), strideY: width, u: [UInt8](repeating: 128, count: chroma), strideU: layout.chroma.width,
                                                           v: [UInt8](repeating: 128, count: chroma), strideV: layout.chroma.width))
    }

    private func maker(_ conversions: @escaping () -> Void = {}) -> CallVideoPictureMaker<CallVideoSource, CallVideoSource, Picture> {
        CallVideoPictureMaker(source: { $0.isComplete ? $0 : nil }, frame: { $0.frame }, picture: { source, size in
            conversions()
            return source.upright(size).map { Picture(width: $0.width, height: $0.height, first: $0.bytes[0]) }
        }, keep: { self.kept = $0 })
    }

    func testPicturesAreAsLargeAsTheWatchersNeedAndNeverLarger() throws {
        let shown = try XCTUnwrap(self.maker().make(source(640, 360), for: [1: CGSize(width: 320, height: 180), 2: CGSize(width: 1280, height: 720), 3: CGSize(width: 100, height: 100)]))
        XCTAssertEqual(shown.pictures.mapValues { [$0.width, $0.height] }, [1: [320, 180], 2: [640, 360], 3: [178, 100]])
        XCTAssertEqual(shown.metrics.resolution, CGSize(width: 640, height: 360))
    }

    func testWatchersOfTheSameFittedSizeShareOneConversion() throws {
        var conversions = 0
        let shown = try XCTUnwrap(self.maker { conversions += 1 }.make(source(640, 360), for: [1: CGSize(width: 320, height: 180), 2: CGSize(width: 320, height: 100), 3: CGSize(width: 64, height: 36)]))
        XCTAssertEqual(conversions, 2)
        XCTAssertEqual(kept, [.init(width: 320, height: 180), .init(width: 64, height: 36)])
        XCTAssertEqual(shown.pictures.count, 3)
        XCTAssertEqual(shown.pictures[1], shown.pictures[2])
    }

    func testTheFirstFrameWithoutWatchersOnlyGivesTheMetricsAndLaterWatchersGetPictures() throws {
        var conversions = 0
        let live = maker { conversions += 1 }
        let first = try XCTUnwrap(live.make(source(64, 48, turns: 1), for: [:]))
        XCTAssertTrue(first.pictures.isEmpty)
        XCTAssertEqual(first.metrics.turns, 1)
        XCTAssertNil(live.make(nil, for: [:]))
        XCTAssertNil(live.make(try source(64, 48, value: 7), for: [:]))
        XCTAssertEqual(conversions, 0)
        let later = try XCTUnwrap(live.make(nil, for: [5: CGSize(width: 64, height: 48)]))
        XCTAssertEqual(later.pictures[5], Picture(width: 64, height: 48, first: later.pictures[5]?.first ?? 0))
        XCTAssertNotEqual(later.pictures[5]?.first, 100)
        XCTAssertEqual(conversions, 1)
        XCTAssertNil(live.make(nil, for: [5: CGSize(width: 64, height: 48)]))
        XCTAssertEqual(conversions, 1)
        XCTAssertNotNil(live.make(nil, for: [5: CGSize(width: 64, height: 48), 6: CGSize(width: 32, height: 24)]))
        XCTAssertEqual(conversions, 3)
    }

    func testPicturesStayUprightWhileTheMetricsCarryTheTurn() throws {
        let shown = try XCTUnwrap(self.maker().make(source(48, 32, turns: 1, mirrored: true), for: [1: CGSize(width: 48, height: 32)]))
        XCTAssertEqual([shown.pictures[1]?.width, shown.pictures[1]?.height], [48, 32])
        XCTAssertEqual(shown.metrics.turns, 1)
        XCTAssertTrue(shown.metrics.isMirrored)
        XCTAssertEqual(shown.metrics.displayResolution, CGSize(width: 32, height: 48))
    }

    func testAFrameWithShortPlanesIsDroppedAndTheLastGoodFrameStays() throws {
        let live = maker()
        let good = try XCTUnwrap(live.make(source(64, 48, value: 200), for: [1: CGSize(width: 64, height: 48)]))
        XCTAssertNil(live.make(try source(64, 48, value: 10, cut: 1), for: [1: CGSize(width: 64, height: 48)]))
        let again = try XCTUnwrap(live.make(nil, for: [1: CGSize(width: 64, height: 48), 2: CGSize(width: 16, height: 12)]))
        XCTAssertEqual(again.pictures[1], good.pictures[1])
        XCTAssertEqual(again.pictures[2]?.width, 16)
        XCTAssertNil(self.maker().make(try source(64, 48, cut: 1), for: [1: CGSize(width: 64, height: 48)]))
    }

    private var clock = 100.0
    private var backdrops = 0

    private func backdropMaker() -> CallVideoPictureMaker<CallVideoSource, CallVideoSource, Picture> {
        CallVideoPictureMaker(source: { $0.isComplete ? $0 : nil }, frame: { $0.frame }, picture: { source, size in
            source.upright(size).map { Picture(width: $0.width, height: $0.height, first: $0.bytes[0]) }
        }, backdrop: { source in
            self.backdrops += 1
            return CallVideoBackdrop.pixels(of: source).map { Picture(width: CallVideoBackdrop.side, height: CallVideoBackdrop.side, first: $0[0]) }
        }, now: { self.clock })
    }

    func testTheBackdropIsMadeOnlyForWatchersThatAskAndTenTimesASecondAtMost() throws {
        let live = backdropMaker()
        let wanted = [1: CGSize(width: 64, height: 48)]
        XCTAssertNil(try XCTUnwrap(live.make(source(64, 48), for: wanted)).backdrop)
        XCTAssertEqual(backdrops, 0)
        let first = try XCTUnwrap(live.make(source(64, 48, value: 150), for: wanted, backdrop: true))
        XCTAssertEqual(first.backdrop.map { [$0.width, $0.height] }, [128, 128])
        XCTAssertEqual(backdrops, 1)
        clock += 0.05
        XCTAssertNil(try XCTUnwrap(live.make(source(64, 48, value: 160), for: wanted, backdrop: true)).backdrop)
        XCTAssertEqual(backdrops, 1)
        clock += 0.06
        XCTAssertNotNil(try XCTUnwrap(live.make(source(64, 48, value: 170), for: wanted, backdrop: true)).backdrop)
        XCTAssertEqual(backdrops, 2)
        XCTAssertNil(live.make(nil, for: wanted, backdrop: true), "nothing is new: nothing is made again")
        XCTAssertEqual(backdrops, 2)
    }

    func testTheBackdropFollowsAFrameThatTurnsAtOnceAndAWatcherThatComesLater() throws {
        let live = backdropMaker()
        let wanted = [1: CGSize(width: 64, height: 48)]
        _ = try XCTUnwrap(live.make(source(64, 48), for: wanted, backdrop: true))
        clock += 0.01
        let turned = try XCTUnwrap(live.make(source(64, 48, turns: 1), for: wanted, backdrop: true))
        XCTAssertNotNil(turned.backdrop, "a new turn does not wait for the interval")
        let waiting = backdropMaker()
        _ = try XCTUnwrap(waiting.make(source(64, 48), for: wanted))
        let late = try XCTUnwrap(waiting.make(nil, for: wanted, backdrop: true))
        XCTAssertTrue(late.pictures.isEmpty, "the pictures of the watchers are not made again")
        XCTAssertNotNil(late.backdrop)
        XCTAssertNil(waiting.make(nil, for: wanted, backdrop: true))
    }

    func testTwoConversionsBeforeTheScreenShowsMergeAndNothingIsLost() throws {
        let live = backdropMaker()
        let one = try XCTUnwrap(live.make(source(64, 48), for: [1: CGSize(width: 64, height: 48)], backdrop: true))
        let two = try XCTUnwrap(live.make(nil, for: [1: CGSize(width: 64, height: 48), 2: CGSize(width: 32, height: 24)]))
        let merged = two.merged(over: one)
        XCTAssertEqual(Set(merged.pictures.keys), [1, 2])
        XCTAssertEqual(merged.pictures[1], two.pictures[1])
        XCTAssertNotNil(merged.backdrop, "the backdrop of the older one stays")
        let turned = try XCTUnwrap(live.make(source(64, 48, turns: 1), for: [3: CGSize(width: 8, height: 6)]))
        XCTAssertEqual(Set(turned.merged(over: one).pictures.keys), [3], "a frame that turns replaces the older one whole")
    }
}
