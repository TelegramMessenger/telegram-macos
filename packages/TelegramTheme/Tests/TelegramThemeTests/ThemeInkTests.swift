#if !os(macOS)
import Colors; import Foundation
import ColorPalette
import LoomCore; import LoomGeometry; import LoomUI
import SwiftSignalKit
import TelegramCore
import ThemeInk
import ThemeSettings
import XCTest
@testable import TelegramTheme

final class ThemeInkTests: XCTestCase {
    private var backend = ThemeInkBackend()
    private var scaleBefore: CGFloat = 1

    override func setUp() {
        backend = ThemeInkBackend()
        LoomPictureBackends.current = backend
        scaleBefore = System.backingScale
        System.updateScaleFactor(1)
        clearMessageBubbleImageCache()
        let white = LoomPixelImage(width: 14, height: 9, bytesPerRow: 56, pixels: [UInt8](repeating: 255, count: 504))!
        let artwork = LoomImage(white, size: CGSize(width: 14, height: 9))
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in artwork }, icons: generateIcons(from:bubbled:),
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    }

    override func tearDown() {
        MessageBubbleStyle.apply(.standard)
        System.updateScaleFactor(scaleBefore)
        clearMessageBubbleImageCache()
        LoomPictureBackends.current = nil
    }


    func testCornersAndTailForEveryNeighborAndDirection() {
        let cases: [(MessageBubbleImageNeighbors, [CGFloat], Bool)] = [
            (.none, [16, 16, 16, 16], true), (.both, [16, 8, 16, 8], false), (.bottom, [16, 8, 16, 16], true),
            (.side, [16, 16, 8, 8], false), (.top(side: true), [16, 16, 8, 8], false),
            (.top(side: false), [16, 16, 16, 8], false), (.extracted, [16, 16, 16, 16], false),
        ]
        for (neighbors, radii, tail) in cases {
            for incoming in [false, true] {
                let actual = messageBubbleArguments(shape: .standard, incoming: incoming, neighbors: neighbors)
                XCTAssertEqual([actual.topLeftRadius, actual.topRightRadius, actual.bottomLeftRadius, actual.bottomRightRadius],
                               incoming ? [radii[1], radii[0], radii[3], radii[2]] : radii, "\(neighbors) \(incoming)")
                XCTAssertEqual(actual.drawTail, tail, "\(neighbors)")
            }
        }
    }

    func testABubbleMaskIsOpaqueInsideAndOnItsTailOnly() {
        let variants: [MessageBubbleImageNeighbors] = [.none, .top(side: false), .top(side: true), .bottom, .both, .side, .extracted]
        for scale in [1, 2] {
            System.updateScaleFactor(CGFloat(scale))
            for incoming in [false, true] {
                for neighbors in variants {
                    let (mask, caps) = messageBubbleMaskImage(incoming: incoming, neighbors: neighbors)
                    XCTAssertEqual([mask.width, mask.height], [38 * scale, 32 * scale])
                    XCTAssertEqual([caps.left, caps.right, caps.top, caps.bottom], incoming ? [21, 16, 16, 15] : [16, 21, 16, 15])
                    let tailX = incoming ? 5 : 32, hasTail = neighbors == .none || neighbors == .bottom
                    XCTAssertEqual(mask.alpha(19, 16, scale: scale), 1, accuracy: 0.01)
                    XCTAssertEqual(mask.alpha(tailX, 30, scale: scale), hasTail ? 1 : 0, accuracy: 0.01, "\(neighbors) \(incoming) @\(scale)")
                    XCTAssertEqual(mask.alpha(tailX, 1, scale: scale), 0, accuracy: 0.01)
                }
            }
        }
    }

    func testAnIncomingBubbleIsTheOutgoingOneInAMirror() {
        for neighbors in [MessageBubbleImageNeighbors.none, .bottom, .both, .side] {
            let outgoing = messageBubbleMaskImage(incoming: false, neighbors: neighbors).0, incoming = messageBubbleMaskImage(incoming: true, neighbors: neighbors).0
            for y in 0 ..< 32 {
                for x in 0 ..< 38 { XCTAssertEqual(outgoing.alpha(x, y), incoming.alpha(37 - x, y), accuracy: 0.02, "\(neighbors) \(x) \(y)") }
            }
        }
    }

    func testTheDesktopTailSquaresItsCorner() {
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleRadius": 16, "bubbleRadiusSmall": 6], tail: "tdesktop"))
        for incoming in [false, true] {
            let mask = messageBubbleMaskImage(incoming: incoming, neighbors: .none).0, attached = messageBubbleMaskImage(incoming: incoming, neighbors: .both).0
            func alpha(_ image: LoomPixelImage, _ x: Int, _ y: Int) -> CGFloat { image.alpha(incoming ? 37 - x : x, y) }
            for (x, y, expected) in [(31, 31, 1.0), (36, 31, 1), (35, 23, 0), (33, 20, 0), (0, 0, 0)] {
                XCTAssertEqual(alpha(mask, x, y), CGFloat(expected), accuracy: 0.01, "\(x) \(y) \(incoming)")
            }
            XCTAssertEqual(alpha(attached, 31, 31), 0, accuracy: 0.01)
            XCTAssertEqual(alpha(attached, 34, 31), 0, accuracy: 0.01)
        }
        let corners = messageBubbleCorners(incoming: false, neighbors: .none, inset: 1)
        XCTAssertEqual([corners.topLeft, corners.bottomRight], [15, 0])
    }

    func testANewBubbleStyleReplacesTheKeptMasks() {
        let standard = messageBubbleMaskImage(incoming: false, neighbors: .none).0
        XCTAssertTrue(standard === messageBubbleMaskImage(incoming: false, neighbors: .none).0)
        MessageBubbleStyle.apply(MessageBubbleStyle(tokens: ["bubbleRadius": 12], tail: "none"))
        let (mask, caps) = messageBubbleMaskImage(incoming: false, neighbors: .none)
        XCTAssertEqual([mask.width, mask.height], [30, 24])
        XCTAssertEqual(caps.top, 12)
        XCTAssertEqual(mask.alpha(28, 23), 0, accuracy: 0.01)
        XCTAssertEqual(mask.alpha(12, 12), 1, accuracy: 0.01)
        let generation = MessageBubbleStyle.generation
        MessageBubbleStyle.apply(.standard)
        XCTAssertEqual(MessageBubbleStyle.generation, generation + 1)
        XCTAssertEqual(messageBubbleMaskImage(incoming: false, neighbors: .none).0.alpha(32, 30), 1, accuracy: 0.01)
    }

    func testATintedBubbleKeepsTheColorAndTheShape() {
        let (tinted, caps) = messageBubbleImageModern(incoming: false, fillColor: PlatformColor(0x3366cc).withAlphaComponent(0.5), neighbors: .none)
        XCTAssertEqual(caps.left, 16)
        XCTAssertEqual(tinted.alpha(19, 16), 0.5, accuracy: 0.01)
        XCTAssertEqual(tinted.alpha(32, 1), 0)
        let color = tinted.argb(19, 16)
        for (shift, expected) in [(16, 0x33), (8, 0x66), (0, 0xcc)] { XCTAssertEqual(Int(color >> UInt32(shift) & 0xff), expected, accuracy: 2) }
        let other = messageBubbleImageModern(incoming: false, fillColor: PlatformColor(0xff0000), neighbors: .none).0
        XCTAssertEqual(other.argb(19, 16), 0xffff0000)
    }


    func testABadgeGrowsWithItsLabelAndKeepsTheRimOutside() throws {
        var palette = LoomTheme.light
        palette.colors["badgeFill"] = PlatformColor(0x0000ff).cgColor
        palette.colors["badgeInk"] = PlatformColor(0xff0000).cgColor
        palette.colors["badgeRim"] = PlatformColor.black.cgColor
        func badge(_ state: [String: Value], _ scale: Int) -> LoomPixelImage { ThemeInk.badge.image(state: state, theme: palette, scale: CGFloat(scale), space: deviceColorSpace) }
        for scale in [1, 2] {
            let fresh = badge(["label": .string("NEW")], scale), longer = badge(["label": .string("NOUVEAU")], scale)
            XCTAssertGreaterThan(longer.width, fresh.width)
            XCTAssertEqual(longer.height, fresh.height)
            XCTAssertEqual(fresh.argb(fresh.width / scale / 2, 1, scale: scale), 0xff0000ff)
            XCTAssertEqual(badge(["label": .string("SCAM"), "kind": .string("warning")], scale).height, 16 * scale)
            for size in [7.0, 9.5, 11.0] {
                let live: [String: Value] = ["kind": .string("live"), "fontSize": .double(size)]
                let plain = badge(live, scale), ring = badge(live.merging(["rim": .bool(true)]) { $1 }, scale)
                XCTAssertEqual([ring.width - plain.width, ring.height - plain.height], [4 * scale, 4 * scale])
                XCTAssertEqual(ring.argb(ring.width / scale / 2, 0, scale: scale), 0xff000000)
                XCTAssertEqual(ring.argb(ring.width / scale / 2, 3, scale: scale), 0xff0000ff)
            }
        }
    }


    func testThumbnailsHaveTheirSizeAndArriveOnce() {
        let color: UInt32 = 0xff456789, palette = dayClassicPalette
        let previews: [(CGSize, Signal<LoomPixelImage, NoError>)] = [
            (CGSize(width: 80, height: 55), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [])),
            (CGSize(width: 132, height: 86), themeThumbnailBackground(palette: palette, bubbled: true, wallpaper: .color(color), emoticonThemes: [], source: .widget)),
            (CGSize(width: 70, height: 80), chatThemeThumbnailBackground(palette: palette, bubbled: true, backgroundMode: .color(color: LoomTheme.rgb(color)))),
        ]
        for (size, preview) in previews {
            let complete = expectation(description: "\(size)")
            var results = 0
            let disposable = preview.start(next: { image in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(image.pixelSize, size)
                XCTAssertEqual(image.argb(0, 0), color)
                results += 1
            }, completed: { complete.fulfill() })
            wait(for: [complete], timeout: 5)
            disposable.dispose()
            XCTAssertEqual(results, 1)
        }
    }

    func testAPlainThumbnailIsTheChatBackground() {
        for palette in [dayClassicPalette, darkPalette] {
            let complete = expectation(description: palette.name)
            let disposable = themeThumbnailBackground(palette: palette, bubbled: false, wallpaper: .color(0xff456789), emoticonThemes: []).start(next: { image in
                for (x, y) in [(0, 0), (17, 15), (69, 43)] { XCTAssertEqual(image.argb(x, y), palette.chatBackground.argb) }
            }, completed: { complete.fulfill() })
            wait(for: [complete], timeout: 5)
            disposable.dispose()
        }
    }

    private func preview(_ palette: ColorPalette, _ wallpaper: Wallpaper, _ color: UInt32) -> LoomPixelImage {
        renderThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: .color(color: PlatformColor(color).cgColor), artwork: TelegramThemeHooks.shared.image)
    }

    func testAPreviewShowsTheWallpaperOnlyWhenThereIsOne() {
        let palette = dayClassicPalette, plain = preview(palette, .none, 0x456789), wallpaper = preview(palette, .color(0xff456789), 0x456789)
        XCTAssertEqual(wallpaper.pixelSize, CGSize(width: 320, height: 320))
        XCTAssertEqual(plain.argb(260, 105), palette.chatBackground.argb)
        XCTAssertEqual(wallpaper.argb(260, 105), 0xff456789)
    }

    func testAPreviewPutsThePaletteWhereItBelongs() {
        for palette in [dayClassicPalette, darkPalette, nightAccentPalette] {
            let image = preview(palette, .color(0xff456789), 0x456789)
            for (x, y, color) in [(160, 10, palette.background), (160, 300, palette.background), (38, 25, palette.grayForeground),
                                  (293, 25, palette.accentIcon), (27, 295, palette.grayIcon), (293, 295, palette.grayIcon), (85, 215, palette.bubbleBackground_incoming)] {
                XCTAssertEqual(image.argb(x, y), color.argb, "\(palette.name) \(x) \(y)")
            }
        }
    }

    func testPreviewBubblesTakeTheirPlaceAndGradient() throws {
        for scale in [1, 2] {
            System.updateScaleFactor(CGFloat(scale))
            for stops in ["#ff0000", "#ff0000,#0000ff"] {
                let palette = try XCTUnwrap(importPalette(contents: "name = Preview\nbubbleBackground_incoming = #00ff00\nbubbleBackground_outgoing = \(stops)"))
                let image = preview(palette, .color(0xff000000), 0)
                XCTAssertEqual(image.argb(85, 215, scale: scale), 0xff00ff00)
                XCTAssertEqual(image.argb(85, 231, scale: scale), 0xff000000)
                XCTAssertEqual(image.argb(235, 229, scale: scale), 0xff000000)
                let top = image.argb(235, 233, scale: scale), bottom = image.argb(235, 256, scale: scale)
                XCTAssertGreaterThan(top >> 16 & 0xff, top & 0xff)
                if stops.contains(",") { XCTAssertGreaterThan(bottom & 0xff, bottom >> 16 & 0xff) } else { XCTAssertEqual([top, bottom], [0xffff0000, 0xffff0000]) }
            }
        }
    }
}
#endif
