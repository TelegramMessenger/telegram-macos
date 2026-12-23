import Foundation
import InAppSettings
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class InstantPageV2MediaSizingTests: XCTestCase {
    private func layout(_ blocks: [InstantPageBlock], image: TelegramMediaImage? = nil, rtl: Bool = false, width: CGFloat = 320) -> InstantPageV2Layout {
        return instantPageTestLayout(blocks, image: image, rtl: rtl, width: width, inset: 8.0, revealRects: true)
    }

    func testButtonRowsPreserveSourceOrderActionsAndMirroredGeometry() throws {
        let buttons = (0 ..< 9).map { index -> InstantPageButton in
            let title: RichText = index == 2 ? instantPageDisabledButtonText(.plain("Off")) : .plain("\(index)")
            let data = MemoryBuffer(data: Data([UInt8(index)]))
            let action: ReplyMarkupButtonAction = index == 1 ? .url("🦆") : .callback(requiresPassword: false, data: data)
            return InstantPageButton(text: title, action: action, color: .danger, isLink: index == 1)
        }
        for alignment in [InstantPageButtonRowAlignment.justify, .left, .center, .right] {
            let block = InstantPageBlock.buttonRow(alignment: alignment, buttons: buttons)
            guard case let .buttonRow(left)? = layout([block], width: 180).items.first,
                  case let .buttonRow(right)? = layout([block], rtl: true, width: 180).items.first else {
                return XCTFail("Expected a button row")
            }
            XCTAssertEqual(left.buttons.map { $0.attachment.button }, buttons)
            XCTAssertEqual(left.buttons.map { $0.attachment.isEnabled }, buttons.indices.map { $0 != 2 })
            XCTAssertEqual(right.buttons.map { $0.attachment.button }, buttons)
            XCTAssertGreaterThan(try XCTUnwrap(left.buttons.last).frame.minY, 0)
            for (normal, mirrored) in zip(left.buttons, right.buttons) {
                XCTAssertEqual(normal.frame.minX + mirrored.frame.maxX, 180, accuracy: 0.001)
                XCTAssertEqual(normal.frame.minY, mirrored.frame.minY)
            }
        }
    }

    func testMediaPlaceholdersKeepPerBlockHeightAndFallbackRules() throws {
        let caption = InstantPageCaption(text: .empty, credit: .empty)
        let id = MediaId(namespace: Namespaces.Media.CloudFile, id: 1)
        let blocks: [InstantPageBlock] = [.image(id: id, caption: caption, url: nil, webpageId: nil, spoiler: false),
                                         .audio(id: id, caption: caption), .document(id: id, caption: caption),
                                         .collage(items: [], caption: caption), .slideshow(items: [], caption: caption)]
        let result = layout(blocks)
        XCTAssertEqual(result.items.map { $0.frame.height }, [53, 53, 228, 228])
        XCTAssertEqual(result.items.map { $0.frame.minX }, [8, 8, 8, 8])
        XCTAssertTrue(result.allMedias().isEmpty)
    }

    func testHeadingAndThinkingRetainTheirTypographyAndRevealPolicy() throws {
        let result = layout([.heading(text: .plain("Heading"), level: 4), .thinking(.plain("Thinking")), .paragraph(.plain("Paragraph"))])
        let text = result.items.compactMap { item -> InstantPageV2TextItem? in
            guard case let .text(text) = item else { return nil }
            return text
        }
        XCTAssertEqual(text.map { $0.textItem.text.string }, ["Heading", "Thinking", "Paragraph"])
        XCTAssertEqual(text.map(\.isThinking), [false, true, false])
        let fonts = text.compactMap { $0.textItem.text.spans.first?.font }
        XCTAssertEqual(fonts.map(\.pointSize), [16, 17, 17])
        let thinking = try XCTUnwrap(text.first(where: \.isThinking))
        XCTAssertNotEqual(thinking.textItem.text.spans.first?.color, .black)
        XCTAssertNotNil(thinking.textItem.lines.first?.characterRects)
    }

    func testCoverCaptionAndVisualGroupsKeepTheirMediaAndFrames() throws {
        let id = MediaId(namespace: Namespaces.Media.LocalImage, id: 1)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 120, height: 80),
                                                                resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: id, representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let caption = InstantPageCaption(text: .plain("Caption"), credit: .plain("Credit"))
        let photo = InstantPageBlock.image(id: id, caption: caption, url: "https://example.com", webpageId: nil, spoiler: true)
        let cover = layout([.cover(photo)], image: image)
        let ordinary = layout([photo], image: image)
        XCTAssertEqual(try XCTUnwrap(cover.items.last).frame.height, try XCTUnwrap(ordinary.items.last).frame.height + 14)

        let group = layout([.collage(items: [photo, .divider], caption: caption), .slideshow(items: [photo, .divider], caption: caption)], image: image)
        XCTAssertEqual(group.allMedias().map(\.index), [0, 1])
        XCTAssertEqual(group.allMedias().map { $0.url?.url }, ["https://example.com", "https://example.com"])
        guard case let .mediaImage(item)? = group.items.first else { return XCTFail("Expected the collage image") }
        XCTAssertTrue(item.spoiler)
    }

    func testPortraitIsScaledProportionallyToHeightCap() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 1080, height: 2400),
            availableWidth: 320,
            maxHeight: 320
        )
        XCTAssertEqual(size, CGSize(width: 144, height: 320))
    }

    func testLandscapeMediaKeepsWidthConstraint() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 1920, height: 1080),
            availableWidth: 320,
            maxHeight: 320
        )
        XCTAssertEqual(size, CGSize(width: 320, height: 180))
    }

    func testSquareMediaKeepsOriginalAspectRatio() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 800, height: 800),
            availableWidth: 320,
            maxHeight: 320
        )
        XCTAssertEqual(size, CGSize(width: 320, height: 320))
    }

    func testSmallMediaIsNotUpscaled() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 90, height: 120),
            availableWidth: 320,
            maxHeight: 320
        )
        XCTAssertEqual(size, CGSize(width: 90, height: 120))
    }

    func testVeryTallMediaAlsoHonorsAbsoluteHeightCap() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 2000, height: 8000),
            availableWidth: 1500,
            maxHeight: 1000
        )
        XCTAssertEqual(size, CGSize(width: 250, height: 1000))
    }

    func testUnknownDimensionsRetainExistingPlaceholderBehavior() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 0, height: 0),
            availableWidth: 320,
            maxHeight: 320
        )
        XCTAssertEqual(size, CGSize(width: 320, height: 0))
    }

    func testUncappedPortraitDoesNotForceWideChatBubble() {
        let mediaWidth: CGFloat = 120
        let x = instantPageV2MediaOriginX(
            horizontalInset: 0,
            availableWidth: 320,
            mediaWidth: mediaWidth,
            bleedAmount: 0,
            shrinkToContent: true
        )
        XCTAssertEqual(x, 0)
        XCTAssertEqual(x + mediaWidth, 120)
    }

    func testHeightCappedPortraitAlsoStartsAtContentOrigin() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 1080, height: 2400),
            availableWidth: 320,
            maxHeight: 320
        )
        let x = instantPageV2MediaOriginX(
            horizontalInset: 5,
            availableWidth: 320,
            mediaWidth: size.width,
            bleedAmount: 0,
            shrinkToContent: true
        )
        XCTAssertEqual(size, CGSize(width: 144, height: 320))
        XCTAssertEqual(x, 5)
    }

    func testHeightCappedNonChatPortraitRemainsCentered() {
        let size = instantPageV2FittedMediaSize(
            CGSize(width: 1080, height: 2400),
            availableWidth: 320,
            maxHeight: 320
        )
        let x = instantPageV2MediaOriginX(
            horizontalInset: 5,
            availableWidth: 320,
            mediaWidth: size.width,
            bleedAmount: 0,
            shrinkToContent: false
        )
        XCTAssertEqual(size, CGSize(width: 144, height: 320))
        XCTAssertEqual(x, 93)
    }

    func testOrdinaryInstantViewStillCentersNarrowMedia() {
        let x = instantPageV2MediaOriginX(
            horizontalInset: 0,
            availableWidth: 320,
            mediaWidth: 120,
            bleedAmount: 0,
            shrinkToContent: false
        )
        XCTAssertEqual(x, 100)
    }

    func testFullBleedMediaKeepsBleedOrigin() {
        let x = instantPageV2MediaOriginX(
            horizontalInset: 0,
            availableWidth: 340,
            mediaWidth: 340,
            bleedAmount: 10,
            shrinkToContent: true
        )
        XCTAssertEqual(x, -10)
    }
}
