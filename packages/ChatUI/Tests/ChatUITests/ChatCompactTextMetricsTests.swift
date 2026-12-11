import AppKit
import CoreText
import XCTest
import LoomUI
import TGUIKit
@testable import ChatUI

final class ChatCompactTextMetricsTests: XCTestCase {
    private func attributed(_ string: String, extra: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.normal(.text),
            .foregroundColor: NSColor.black
        ]
        for (key, value) in extra {
            attributes[key] = value
        }
        return NSAttributedString(string: string, attributes: attributes)
    }

    func testLastLineAndBodyHandleLTRTrailingWhitespaceAndRTL() throws {
        let single = try XCTUnwrap(ChatCompactTextLayout.body(attributed("Hello world   "), maxWidth: 300))
        let singleClean = try XCTUnwrap(ChatCompactTextLayout.body(attributed("Hello world"), maxWidth: 300))
        let singleLast = try XCTUnwrap(ChatCompactRowGeometry.lastLine(single))
        let cleanLast = try XCTUnwrap(ChatCompactRowGeometry.lastLine(singleClean))
        XCTAssertTrue(singleLast.single)
        XCTAssertEqual(singleLast.width, cleanLast.width)

        let multi = try XCTUnwrap(ChatCompactTextLayout.body(attributed("First line of text that definitely wraps onto a second line"), maxWidth: 120))
        XCTAssertGreaterThan(multi.lines.count, 1)
        let multiLast = try XCTUnwrap(ChatCompactRowGeometry.lastLine(multi))
        XCTAssertFalse(multiLast.single)
        XCTAssertGreaterThan(multiLast.width, 0)

        let rtl = try XCTUnwrap(ChatCompactTextLayout.body(attributed("مرحبا بالعالم"), maxWidth: 200))
        XCTAssertNil(ChatCompactRowGeometry.lastLine(rtl))

        let styled = NSMutableAttributedString(attributedString: attributed("Strike and link"))
        styled.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: 6))
        styled.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 11, length: 4))
        styled.addAttribute(.link, value: "https://telegram.org", range: NSRange(location: 11, length: 4))
        let decorations = ChatCompactTextLayout.Decorations(
            strokeLinks: true,
            isDomainLink: { _, _ in true },
            vouchedKeys: ["NSLink"],
            highlight: (NSRange(location: 0, length: 6), NSColor.yellow.cgColor)
        )
        let decorated = try XCTUnwrap(ChatCompactTextLayout.body(styled, maxWidth: 240, decorations: decorations))
        XCTAssertEqual(decorated.fills.count, 2)
        XCTAssertEqual(decorated.backgroundFills.count, 2)
    }

    func testMediaBubbleHeaderStartsAtTheBubbleContentInset() {
        let dateSize = CGSize(width: 34, height: 12)
        for incoming in [true, false] {
            let geometry = ChatCompactMediaGeometry(
                width: 480,
                size: CGSize(width: 220, height: 160),
                incoming: incoming,
                hasBubble: true,
                blockWidth: 300,
                date: dateSize,
                state: nil,
                read: nil,
                caption: nil,
                chrome: .none
            )
            let row = ChatCompactRowGeometry.self
            let nameX = geometry.bubble.minX + ChatCompactMediaGeometry.cornerInset + row.bubbleInset + (incoming ? row.additionInset : 0)
            XCTAssertEqual(geometry.media.minX + ChatCompactMediaGeometry.headerLeading(hasBubble: true), nameX, accuracy: 0.001)
        }
    }

    func testMediaGeometryProjectsRightFramesForBubbleAudioAndCard() throws {
        let dateSize = CGSize(width: 34, height: 12)
        let stateSize = CGSize(width: 14, height: 12)
        let readSize = CGSize(width: 14, height: 12)
        let failedSize = CGSize(width: 12, height: 12)
        let ltrCaption = try XCTUnwrap(ChatCompactTextLayout.body(attributed("A short caption"), maxWidth: 220))
        let rtlCaption = try XCTUnwrap(ChatCompactTextLayout.body(attributed("مرحبا بالعالم"), maxWidth: 220))

        let bubbleOverlay = ChatCompactMediaGeometry(
            width: 480,
            size: CGSize(width: 220, height: 160),
            incoming: false,
            hasBubble: true,
            blockWidth: 300,
            date: dateSize,
            state: stateSize,
            read: readSize,
            sending: true,
            failed: failedSize,
            caption: nil,
            chrome: .none
        )
        let expectedOverlayRight = ChatCompactRowGeometry.rightFrames(
            .init(date: dateSize, state: stateSize, read: readSize, sending: true, failed: failedSize),
            isIncoming: false,
            leading: 0
        )
        let overlayDate = try XCTUnwrap(expectedOverlayRight.date)
        XCTAssertEqual(bubbleOverlay.date, overlayDate.offsetBy(dx: bubbleOverlay.stamp.minX + 4, dy: bubbleOverlay.stamp.minY))
        XCTAssertEqual(bubbleOverlay.state, expectedOverlayRight.state?.offsetBy(dx: bubbleOverlay.stamp.minX + 4, dy: bubbleOverlay.stamp.minY))
        XCTAssertEqual(bubbleOverlay.read, expectedOverlayRight.read?.offsetBy(dx: bubbleOverlay.stamp.minX + 4, dy: bubbleOverlay.stamp.minY))
        XCTAssertEqual(bubbleOverlay.failed, expectedOverlayRight.failed?.offsetBy(dx: bubbleOverlay.stamp.minX + 4, dy: bubbleOverlay.stamp.minY))
        XCTAssertNotNil(bubbleOverlay.sending)

        let bubbleWithLtrCaption = ChatCompactMediaGeometry(
            width: 480,
            size: CGSize(width: 220, height: 160),
            incoming: true,
            hasBubble: true,
            blockWidth: 300,
            date: dateSize,
            state: nil,
            read: nil,
            caption: .host(ltrCaption),
            chrome: .none
        )
        let bubbleWithRtlCaption = ChatCompactMediaGeometry(
            width: 480,
            size: CGSize(width: 220, height: 160),
            incoming: true,
            hasBubble: true,
            blockWidth: 300,
            date: dateSize,
            state: nil,
            read: nil,
            caption: .host(rtlCaption),
            chrome: .none
        )
        XCTAssertLessThan(bubbleWithLtrCaption.height, bubbleWithRtlCaption.height)

        let audio = ChatCompactMediaGeometry(
            audioWidth: 480,
            contentSize: CGSize(width: 220, height: 48),
            incoming: false,
            round: false,
            canTranscribe: false,
            dateBelow: false,
            date: dateSize,
            state: stateSize,
            read: readSize,
            chrome: .none
        )
        let expectedAudioRight = ChatCompactRowGeometry.rightFrames(
            .init(date: dateSize, state: stateSize, read: readSize),
            isIncoming: false,
            leading: 0
        )
        let audioDate = try XCTUnwrap(expectedAudioRight.date)
        XCTAssertEqual(audio.date, audioDate.offsetBy(dx: audio.stamp.minX, dy: audio.stamp.minY))
        XCTAssertEqual(audio.state, expectedAudioRight.state?.offsetBy(dx: audio.stamp.minX, dy: audio.stamp.minY))
        XCTAssertEqual(audio.read, expectedAudioRight.read?.offsetBy(dx: audio.stamp.minX, dy: audio.stamp.minY))
    }

    func testPrepareFileNameTruncatesOnlyWhenWiderThanLimit() throws {
        let short = try XCTUnwrap(ChatCompactAttachmentItem.prepareFileName("note.txt", color: .black, width: 200))
        XCTAssertLessThan(short.size.width, 200)

        let longName = "very_long_archive_document_filename_2026_11_29_final_release_v2.tar.gz"
        let truncated = try XCTUnwrap(ChatCompactAttachmentItem.prepareFileName(longName, color: .black, width: 120))
        XCTAssertLessThanOrEqual(truncated.size.width, 121)
        XCTAssertEqual(truncated.lines.count, 1)
    }

    func testCTLineHelpersAndRightFramesOffsetBy() {
        let ltrLine = CTLineCreateWithAttributedString(attributed("Hello   "))
        let cleanLine = CTLineCreateWithAttributedString(attributed("Hello"))
        let rtlLine = CTLineCreateWithAttributedString(attributed("שלום"))
        let emptyLine = CTLineCreateWithAttributedString(attributed(""))

        XCTAssertFalse(ltrLine.chatGlyphRuns.isEmpty)
        XCTAssertFalse(ltrLine.chatFirstRunIsRTL)
        XCTAssertTrue(rtlLine.chatFirstRunIsRTL)
        XCTAssertTrue(emptyLine.chatGlyphRuns.isEmpty)
        XCTAssertFalse(emptyLine.chatFirstRunIsRTL)
        XCTAssertEqual(ltrLine.chatTrimmedWidth, cleanLine.chatTrimmedWidth)
        XCTAssertEqual(ltrLine.chatRawTrimmedWidth, cleanLine.chatRawTrimmedWidth, accuracy: 0.001)
        XCTAssertEqual(emptyLine.chatTrimmedWidth, 0)

        let frames = ChatCompactRowGeometry.RightFrames(
            date: CGRect(x: 2, y: 1, width: 30, height: 12),
            state: CGRect(x: 34, y: 1, width: 12, height: 12),
            read: nil,
            sending: CGRect(x: 48, y: 2, width: 10, height: 10),
            failed: nil,
            effect: CGRect(x: 0, y: 1, width: 14, height: 14),
            width: 59
        )
        let shifted = frames.offsetBy(dx: 10, dy: 20)
        XCTAssertEqual(shifted.date, CGRect(x: 12, y: 21, width: 30, height: 12))
        XCTAssertEqual(shifted.state, CGRect(x: 44, y: 21, width: 12, height: 12))
        XCTAssertNil(shifted.read)
        XCTAssertEqual(shifted.sending, CGRect(x: 58, y: 22, width: 10, height: 10))
        XCTAssertNil(shifted.failed)
        XCTAssertEqual(shifted.effect, CGRect(x: 10, y: 21, width: 14, height: 14))
        XCTAssertEqual(shifted.width, 59)
    }

    func testTheDateFitsAtTheEndOfTheLastReactionsRowWhenReactionsAreWiderThanTheText() {
        func geometry(lastRowWidth: CGFloat) -> ChatCompactRowGeometry {
            var input = ChatCompactRowGeometry.Input(rowWidth: 700, isIncoming: true, sideButtons: 0,
                                                     text: .init(size: CGSize(width: 260, height: 60), lastLine: (width: 200, single: false), forcesLine: false),
                                                     right: .init(date: CGSize(width: 70, height: 14)))
            input.reactions = .init(size: CGSize(width: 420, height: 60), lastLineWidth: lastRowWidth, oneLine: false)
            return ChatCompactRowGeometry(input)
        }
        let roomy = geometry(lastRowWidth: 200)
        let full = geometry(lastRowWidth: 400)
        XCTAssertLessThan(roomy.height, full.height, "a short last reactions row keeps the date on its line instead of adding one below")
    }

    func testTheDateSharesTheReactionsLineUnderALinkPreview() {
        func geometry(webpageAbove: Bool, reactionsWidth: CGFloat) -> ChatCompactRowGeometry {
            var input = ChatCompactRowGeometry.Input(rowWidth: 600, isIncoming: false, sideButtons: 0,
                                                     text: .init(size: CGSize(width: 220, height: 40), lastLine: (width: 120, single: false), forcesLine: false),
                                                     right: .init(date: CGSize(width: 44, height: 14), read: CGSize(width: 14, height: 14)))
            input.webpage = CGSize(width: 300, height: 220)
            input.webpageAbove = webpageAbove
            input.reactions = .init(size: CGSize(width: reactionsWidth, height: 28), lastLineWidth: reactionsWidth, oneLine: true)
            return ChatCompactRowGeometry(input)
        }
        let below = geometry(webpageAbove: false, reactionsWidth: 90)
        let above = geometry(webpageAbove: true, reactionsWidth: 90)
        XCTAssertEqual(above.height, below.height + ChatCompactRowGeometry.webpageAboveInset, "both put the date on the reactions line; a preview above the text only adds its top inset")
        let wide = geometry(webpageAbove: false, reactionsWidth: 420)
        XCTAssertGreaterThan(wide.height, below.height)
    }

    func testAddingSecondReactionWithWideEditedTimestampDoesNotDoubleCountContentWidth() {
        func geometry(reactionsWidth: CGFloat) -> ChatCompactRowGeometry {
            var input = ChatCompactRowGeometry.Input(
                rowWidth: 700,
                isIncoming: true,
                sideButtons: 0,
                text: .init(size: CGSize(width: 260, height: 120), lastLine: (width: 140, single: false), forcesLine: false),
                right: .init(date: CGSize(width: 165, height: 14))
            )
            input.reactions = .init(size: CGSize(width: reactionsWidth, height: 28), lastLineWidth: reactionsWidth, oneLine: true)
            return ChatCompactRowGeometry(input)
        }
        let one = geometry(reactionsWidth: 55)
        let two = geometry(reactionsWidth: 115)
        XCTAssertEqual(one.bubbleFrame.width, 260 + ChatCompactRowGeometry.innerInset, accuracy: 0.5)
        XCTAssertEqual(two.bubbleFrame.width, 115 + two.rightSize.width + ChatCompactRowGeometry.dateGap + ChatCompactRowGeometry.innerInset, accuracy: 0.5)
        XCTAssertLessThan(two.bubbleFrame.width - one.bubbleFrame.width, 40)
    }
}
