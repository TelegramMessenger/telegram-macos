import InlineResultRules
import Postbox
import TelegramCore
import XCTest

final class InlineMediaRowsTests: XCTestCase {
    private let peer = PeerReference.user(id: 42, accessHash: 0)
    private func file(_ id: Int64) -> TelegramMediaFile { testFile(id, "image/webp") }
    private func result(_ id: Int64, type: String = "gif", missing: Bool = false) -> ChatContextResult {
        .internalReference(.init(queryId: 0, id: String(id), type: type, title: nil, description: nil, image: nil, file: missing ? nil : file(id), message: .auto(caption: "", entities: nil, replyMarkup: nil)))
    }

    func testMediaRowFilteringWidthsAndLargeGrids() {
        let size = NSSize(width: 305, height: 100)
        let missing = [result(11, type: "article"), result(12, missing: true), result(13, type: "photo"), result(14, type: "sticker", missing: true)]
        XCTAssertTrue(makeMediaEnties(missing, peer: peer, isSavedGifs: false, initialSize: size).isEmpty)
        let valid = [result(1), result(2, type: "sticker"), result(3), result(4)]
        for offset in 0 ... valid.count {
            var input = valid; input.insert(contentsOf: missing, at: offset)
            let rows = makeMediaEnties(input, peer: peer, isSavedGifs: false, initialSize: size)
            XCTAssertEqual(rows.map { $0.results.map(\.id) }, [["1", "2", "3"], ["4"]])
            XCTAssertEqual(rows.map(\.entries.count), [3, 1]); XCTAssertEqual(rows.map(\.sizes.count), [3, 1])
            XCTAssertTrue(rows.flatMap(\.sizes).allSatisfy { $0 == NSSize(width: 101, height: 100) })
        }
        for width: CGFloat in [48, 99] {
            let narrow = NSSize(width: width, height: 90)
            let rows = makeMediaEnties([result(1), result(2)], peer: peer, isSavedGifs: true, initialSize: narrow)
            XCTAssertEqual(rows.map(\.sizes), [[narrow], [narrow]]); XCTAssertEqual(rows.map { $0.results.map(\.id) }, [["1"], ["2"]])
        }
        let wideResults = (1 ... 61).map { result(Int64($0)) }
        let wide = makeMediaEnties(wideResults, peer: peer, isSavedGifs: true, initialSize: NSSize(width: 6055, height: 90))
        XCTAssertEqual(wide.count, 1); XCTAssertEqual(wide.first?.sizes.last, NSSize(width: 55, height: 90))
        XCTAssertEqual(wide.first?.results.map(\.id), wideResults.map(\.id))

        let largeResults = (1 ... 6000).map { result(Int64($0)) }
        let large = makeMediaEnties(largeResults, peer: peer, isSavedGifs: true, initialSize: NSSize(width: 729, height: 90))
        XCTAssertEqual(large.count, 858); XCTAssertEqual(large.last?.sizes.count, 1)
        XCTAssertEqual(large.flatMap(\.results).map(\.id), largeResults.map(\.id))
        XCTAssertEqual(large.flatMap(\.entries).compactMap { if case let .gif(_, f) = $0 { return f.media.fileId.id }; return nil }, (1 ... 6000).map(Int64.init))
        XCTAssertTrue(large.flatMap(\.sizes).allSatisfy { $0 == NSSize(width: 104, height: 90) })
    }

    func testInvalidWidthsAndStickerRows() {
        let one = [FoundStickerItem(file: file(1), stringRepresentations: [])]
        for width: CGFloat in [0, -1, .infinity, .nan] {
            let bad = NSSize(width: width, height: 90)
            XCTAssertTrue(makeMediaEnties([result(1)], peer: peer, isSavedGifs: true, initialSize: bad).isEmpty)
            XCTAssertTrue(makeStickerEntries(one, initialSize: bad, scale: 2).isEmpty)
        }
        let three = (1 ... 3).map { FoundStickerItem(file: file(Int64($0)), stringRepresentations: []) }
        let narrow = makeStickerEntries(three, initialSize: NSSize(width: 48, height: 100), scale: 2)
        XCTAssertEqual(narrow.map(\.maxCount), [1, 1, 1]); XCTAssertEqual(narrow.map(\.sizes), Array(repeating: [NSSize(width: 48, height: 48)], count: 3))
        XCTAssertEqual(narrow.flatMap(\.results), three)

        let stickers = (1 ... 6001).map { FoundStickerItem(file: file(Int64($0)), stringRepresentations: []) }
        let rows = makeStickerEntries(stickers, initialSize: NSSize(width: 400, height: 100), scale: 2)
        XCTAssertEqual(rows.count, 1201); XCTAssertEqual(rows.last?.entries.count, 1)
        XCTAssertTrue(rows.allSatisfy { $0.maxCount == 5 && $0.entries.count == $0.results.count && $0.sizes.count == $0.entries.count })
        XCTAssertTrue(rows.flatMap(\.sizes).allSatisfy { $0 == NSSize(width: 80, height: 80) })
        XCTAssertEqual(rows.flatMap(\.results), stickers)
        XCTAssertEqual(rows.flatMap(\.entries).compactMap { if case let .sticker(_, f) = $0 { return f.fileId.id }; return nil }, stickers.map(\.file.fileId.id))
    }

    func testStickersKeepTheirSizeOnTheScreensPixels() {
        let stickers = (1 ... 3).map { FoundStickerItem(file: file(Int64($0)), stringRepresentations: []) }
        let size = NSSize(width: 250, height: 100)
        let side = { (scale: CGFloat) in makeStickerEntries(stickers, initialSize: size, scale: scale).first?.sizes.first?.width }
        XCTAssertEqual(side(1), 83)
        XCTAssertEqual(side(2), 83)
        XCTAssertEqual(side(4), 83.25)
    }
}
