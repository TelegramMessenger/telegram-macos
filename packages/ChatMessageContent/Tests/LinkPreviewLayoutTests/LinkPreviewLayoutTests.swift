import Foundation
import LinkPreviewLayout
import LoomCore
import LoomUI
import PlatformServices
import XCTest

private struct EvenLine: PlatformTextLine {
    let stringRange: NSRange
    var isRightToLeft = false
    var metrics: TextLineMetrics { TextLineMetrics(width: width, ascent: 12, descent: 4, leading: 0) }
    var width: CGFloat { CGFloat(stringRange.length) * 10 }
    var trailingWhitespace: CGFloat { 0 }
    func offset(at index: Int) -> CGFloat {
        let x = CGFloat(index - stringRange.location) * 10
        return isRightToLeft ? width - x : x
    }
    func index(at position: CGPoint) -> Int { stringRange.location + Int(position.x / 10) }
    func spans(of range: NSRange) -> [(minX: CGFloat, maxX: CGFloat)] { [] }
}

final class LinkPreviewLayoutTests: XCTestCase {
    private typealias Asked = (width: CGFloat, cutout: CGSize?)

    private let insets = PlatformEdgeInsets(top: 3, left: 8, bottom: 5, right: 6)
    private let pictureInsets = PlatformEdgeInsets(top: 3)
    private let font = LoomFont.systemFont(ofSize: 13)
    private let photo = CGSize(width: 1280, height: 720)

    private func measure(_ content: LinkPreviewContent, width: CGFloat = 1000, picture: CGSize? = nil, previous: CGSize = CGSize(width: 54, height: 54),
                         text: CGSize? = nil, hasAction: Bool = false, duration: String? = nil,
                         album: CGSize? = nil) -> (result: LinkPreviewMeasurement, asked: Asked?) {
        var asked: Asked?
        let result = LinkPreviewMeasurement(content, width: width, insets: insets, pictureInsets: pictureInsets, picture: picture, previousPictureSize: previous,
                                            hasText: text != nil, hasAction: hasAction, duration: duration.map { .init($0, font: font) },
                                            measureAlbum: album.map { size in { _ in size } }) { width, cutout in
            asked = (width, cutout)
            return text
        }
        return (result, asked)
    }

    private func shape(_ text: String, width: CGFloat, cutout: CGSize?) -> LoomParagraphShape {
        var options = TextSystem.AttributedParagraphOptions()
        options.rules = .textView
        options.lineLimit = 10
        options.defaultFont = font
        options.cutouts = .init(topTrailing: cutout)
        return TextSystem.AttributedParagraph(.init(text, font: font)).shape(width: width, options: options)
    }

    func testPictureSizeFollowsTheAttributeThenTheFileThenTheTheme() {
        func size(_ content: LinkPreviewContent, hasFile: Bool = false, file: CGSize? = nil, album: Bool = false, gradient: Bool = false) -> CGSize? {
            content.pictureSize(image: photo, hasFile: hasFile, file: file, hasAlbum: album, hasGradientWallpaper: gradient)
        }
        let file = CGSize(width: 640, height: 480), theme = LinkPreviewContent(isTheme: true)
        XCTAssertEqual(size(.init()), photo)
        XCTAssertNil(size(.init(), hasFile: true, file: file, album: true))
        XCTAssertEqual(size(.init(attributes: [.stickerPack, .starGift])), CGSize(width: 70, height: 70))
        XCTAssertEqual(size(.init(attributes: [.stickerPack]), hasFile: true, file: file), file)
        XCTAssertEqual(size(.init(attributes: [.stickerPack]), hasFile: true), CGSize(width: 50, height: 50))
        XCTAssertEqual(size(theme, hasFile: true), CGSize(width: 200, height: 200))
        XCTAssertEqual(size(theme), CGSize(width: 260, height: 260))
        XCTAssertEqual(size(theme, gradient: true), CGSize(width: 200, height: 200))
        XCTAssertEqual(size(.init(isLoadingStory: true), hasFile: true, file: file, gradient: true), CGSize(width: 9, height: 16))
    }

    func testLargePictureRulesKeepTheirOrder() {
        func large(_ content: LinkPreviewContent, _ picture: CGSize? = nil) -> Bool { content.showsLargePicture(picture ?? photo) }
        XCTAssertTrue(large(.init(attributes: [.stickerPack], isLoadingStory: true)))
        XCTAssertFalse(large(.init(attributes: [.stickerPack, .giftAuction], forcesLargePicture: true)))
        XCTAssertTrue(large(.init(attributes: [.giftAuction, .stickerPack], forcesLargePicture: false)))
        XCTAssertFalse(large(.init(type: "photo", forcesLargePicture: false)))
        XCTAssertFalse(large(.init(type: "telegram_ad")))
        XCTAssertTrue(large(.init(type: "telegram_ad", text: "ad", prefersLargePicture: true)))
        XCTAssertTrue(large(.init(type: "telegram_theme", text: "theme"), CGSize(width: 10, height: 10)))
        XCTAssertFalse(large(.init(type: "photo"), CGSize(width: 199, height: 400)))
        XCTAssertTrue(large(.init(type: "photo"), CGSize(width: 200, height: 400)))
        XCTAssertFalse(large(.init(type: "telegram_user")))
    }

    func testArticlesAreLargeOnlyForKnownSitesInstantPagesOrBlankText() {
        func large(_ content: LinkPreviewContent) -> Bool { content.showsLargePicture(photo) }
        XCTAssertFalse(large(.init(type: "article", text: "text")))
        XCTAssertTrue(large(.init(type: "article", website: "Instagram", text: "text")))
        XCTAssertTrue(large(.init(type: "article", text: "text", hasInstantPage: true)))
        XCTAssertTrue(large(.init(type: "article")))
        XCTAssertTrue(large(.init(type: "article", text: " \n\u{2028}")))
        XCTAssertTrue(large(.init(text: "")))
        XCTAssertFalse(large(.init(website: "twitter", text: "🤡")))
    }

    func testSmallPictureCutsTheTextAndKeepsTheRowTall() {
        let (result, asked) = measure(.init(type: "article", text: "a"), picture: photo, text: CGSize(width: 20, height: 16))
        XCTAssertEqual(asked?.width, 300)
        XCTAssertEqual(asked?.cutout, CGSize(width: 70, height: 64))
        XCTAssertEqual(result.contentSize, CGSize(width: 300, height: 57))
        XCTAssertEqual(result.pictureSize, CGSize(width: 54, height: 54))
        XCTAssertEqual(result.pictureFill, CGSize(width: 534, height: 300))
        XCTAssertFalse(result.isLargePicture)
        XCTAssertEqual(measure(.init(type: "article", text: "a"), picture: photo).result.contentSize, CGSize(width: 300, height: 0))
    }

    func testLargePictureStandsUnderTheText() {
        let (result, asked) = measure(.init(type: "photo"), picture: photo, text: CGSize(width: 90, height: 32), hasAction: true)
        XCTAssertEqual(asked?.width, 300)
        XCTAssertNil(asked?.cutout)
        XCTAssertTrue(result.isLargePicture)
        XCTAssertEqual(result.pictureSize, CGSize(width: 300, height: 168))
        XCTAssertEqual(result.contentSize, CGSize(width: 300, height: 203))
        XCTAssertEqual(result.pictureFill, CGSize(width: 298, height: 168))
    }

    func testTallPicturesBecomeSquareExceptInStoriesThemesAndAuctions() {
        let tall = CGSize(width: 900, height: 1600)
        XCTAssertEqual(measure(.init(type: "photo"), picture: tall).result.pictureSize, CGSize(width: 300, height: 300))
        XCTAssertEqual(measure(.init(type: "photo", hasStory: true), picture: tall).result.contentSize, CGSize(width: 168, height: 300))
        let theme = measure(.init(type: "telegram_theme", isTheme: true), picture: CGSize(width: 260, height: 260)).result
        XCTAssertEqual(theme.pictureSize, CGSize(width: 260, height: 260))
        XCTAssertEqual(theme.pictureFill, theme.pictureSize)
        XCTAssertEqual(measure(.init(type: "telegram_auction", attributes: [.giftAuction]), picture: CGSize(width: 150, height: 150)).result.pictureSize,
                       CGSize(width: 150, height: 150))
    }

    func testNarrowRowsShrinkEverything() {
        let (large, asked) = measure(.init(type: "photo"), width: 114, picture: photo, text: CGSize(width: 80, height: 48))
        XCTAssertEqual(asked?.width, 100)
        XCTAssertEqual(large.pictureSize, CGSize(width: 100, height: 100))
        XCTAssertEqual(large.contentSize, CGSize(width: 100, height: 151))
        let plain = measure(.init(text: "a"), width: 114, text: CGSize(width: 130, height: 16)).result
        XCTAssertEqual(plain.contentSize, CGSize(width: 130, height: 16))
    }

    func testAlbumAddsItsHeightAndMayWidenTheText() {
        let (result, asked) = measure(.init(type: "telegram_album"), previous: CGSize(width: 7, height: 9), text: CGSize(width: 40, height: 16),
                                      album: CGSize(width: 320, height: 200))
        XCTAssertEqual(asked?.width, 320)
        XCTAssertEqual(result.contentSize, CGSize(width: 320, height: 222))
        XCTAssertEqual(result.pictureSize, CGSize(width: 7, height: 9))
        XCTAssertNil(result.pictureFill)
        XCTAssertEqual(measure(.init(), album: CGSize(width: 90, height: 20)).result.contentSize, CGSize(width: 300, height: 26))
    }

    func testDurationIsCenteredInThePictureWidth() throws {
        XCTAssertNil(measure(.init(type: "video"), picture: photo).result.duration)
        let duration = try XCTUnwrap(measure(.init(type: "video", hasStory: true), picture: CGSize(width: 900, height: 1600), duration: "1:05").result.duration)
        XCTAssertEqual(duration.width, 168)
        XCTAssertEqual(duration.label.string, "1:05")
        XCTAssertEqual(duration.numberOfLines, 1)
    }

    func testShapedTextWrapsBesideTheSmallPicture() {
        let samples = ["wrapped text ", "טקסט בעברית ", "🤡 👩‍👩‍👧 "].map { String(repeating: $0, count: 200) }
        for text in samples {
            var free = 0, cut = 0
            for picture in [nil, photo] {
                let result = LinkPreviewMeasurement(.init(type: "article", text: text), width: 214, insets: insets, pictureInsets: pictureInsets, picture: picture,
                                                    previousPictureSize: .zero, hasText: true, hasAction: false) { width, cutout in
                    let shape = shape(text, width: width, cutout: cutout)
                    XCTAssertEqual(shape.lines.count, 10)
                    XCTAssertTrue(shape.truncated)
                    let first = shape.lines.first?.range.length ?? 0
                    if cutout == nil { free = first } else { cut = first }
                    return shape.size
                }
                XCTAssertGreaterThan(result.contentSize.height, 57)
                XCTAssertGreaterThanOrEqual(result.contentSize.width, 200)
            }
            XCTAssertGreaterThan(cut, 0)
            XCTAssertLessThan(cut, free)
        }
    }

    func testLinkSpanSharesItsEdgesWithTheNeighbours() {
        let text = "go to link" as NSString, line = EvenLine(stringRange: NSRange(location: 0, length: 10))
        func span(_ link: NSRange, _ line: EvenLine, continues: Bool = false) -> CGRect {
            let span = ArticleTextGeometry.linkSpan(link, in: line, start: line.stringRange.location, width: 120, text: text, continues: continues,
                                                    isRightToLeft: line.isRightToLeft)
            return CGRect(x: span.x, y: 0, width: span.width, height: 0)
        }
        let link = NSRange(location: 6, length: 4), mirrored = EvenLine(stringRange: line.stringRange, isRightToLeft: true)
        XCTAssertEqual(span(link, line), CGRect(x: 55, y: 0, width: 40, height: 0))
        XCTAssertEqual(span(NSRange(location: 0, length: 2), line), CGRect(x: 0, y: 0, width: 15, height: 0))
        XCTAssertEqual(span(link, line, continues: true), CGRect(x: 55, y: 0, width: 65, height: 0))
        XCTAssertEqual(span(link, mirrored, continues: true), CGRect(x: 5, y: 0, width: 40, height: 0))
    }

    func testLinkSpanStepsOverAWholeEmoji() {
        let line = EvenLine(stringRange: NSRange(location: 0, length: 5))
        let span = ArticleTextGeometry.linkSpan(NSRange(location: 2, length: 3), in: line, start: 0, width: 50, text: "🤡abc" as NSString, continues: false, isRightToLeft: false)
        XCTAssertEqual(span.x, 10)
        XCTAssertEqual(span.width, 35)
    }

    func testWordStopsAtPunctuationAndTheEnds() {
        let text = "snake_case, слово" as NSString
        XCTAssertEqual(ArticleTextGeometry.word(at: 3, in: text), NSRange(location: 0, length: 10))
        XCTAssertEqual(ArticleTextGeometry.word(at: 16, in: text), NSRange(location: 12, length: 5))
        XCTAssertNil(ArticleTextGeometry.word(at: 10, in: text))
        XCTAssertNil(ArticleTextGeometry.word(at: 17, in: text))
        XCTAssertNil(ArticleTextGeometry.word(at: -1, in: text))
        XCTAssertNil(ArticleTextGeometry.word(at: 0, in: ""))
    }

    func testSelectionCoversOnlyThisLine() {
        let range = NSRange(location: 10, length: 6), frame = CGRect(x: 4, y: 20, width: 60, height: 16)
        let line = EvenLine(stringRange: range)
        func selection(_ selected: NSRange) -> CGRect { ArticleTextGeometry.selection(selected, in: line, lineRange: range, frame: frame) }
        XCTAssertEqual(selection(NSRange(location: 0, length: 13)), CGRect(x: 4, y: 18, width: 30, height: 22))
        XCTAssertEqual(selection(NSRange(location: 14, length: 40)), CGRect(x: 44, y: 18, width: 20, height: 22))
        XCTAssertEqual(selection(NSRange(location: 0, length: 10)), .zero)
    }
}
