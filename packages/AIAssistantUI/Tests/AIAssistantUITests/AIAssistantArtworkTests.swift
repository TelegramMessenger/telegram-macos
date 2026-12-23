import CoreGraphics
import Foundation
import ImageIO
import LocalAgent
import LoomAppKit
import LoomCore
import LoomUI
import XCTest
@testable import AIAssistantUI

final class AIAssistantArtworkTests: XCTestCase {
    private func bytes(_ image: CGImage?) throws -> Data {
        try XCTUnwrap(try XCTUnwrap(image).dataProvider?.data) as Data
    }

    private func avatar(_ emoji: String, palette: Int = 0, shape: Int = 0, size: CGFloat, drawsEmoji: Bool = true) throws -> Data {
        try bytes(AIAgentAvatarArtwork.image(emoji: emoji, palette: palette, shape: shape, size: size, drawsEmoji: drawsEmoji))
    }

    private func loaded(_ name: String, side: CGFloat, scale: CGFloat) throws -> Data {
        var result: CGImage?
        _ = AIAgentAvatarLoomImages().loadImage(name, size: CGSize(width: side, height: side), scale: scale) { image, _ in result = image }
        return try bytes(result)
    }

    private func export(_ kind: String, _ image: CGImage?) {
        guard let folder = ProcessInfo.processInfo.environment["AI_ARTWORK_DIR"], let image,
              let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder).appendingPathComponent(kind + ".png") as CFURL, "public.png" as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        _ = CGImageDestinationFinalize(destination)
    }

    func testEveryShapeAndGlyphAtOneAndTwoTimes() throws {
        for size: CGFloat in [80, 160] {
            for shape in 0 ..< 6 {
                let image = try XCTUnwrap(AIAgentAvatarArtwork.image(emoji: "🤖", palette: shape, shape: shape, size: size))
                XCTAssertEqual(image.width, Int(size))
                XCTAssertNotEqual(try bytes(image), try avatar("🤖", palette: shape, shape: shape, size: size, drawsEmoji: false))
                export("robot-\(shape)-\(Int(size))", image)
            }
            for (name, emoji) in [("family", "👨‍👩‍👧‍👦"), ("flag", "🇮🇹"), ("missing", "\u{E000}"), ("empty", "")] {
                export("\(name)-0-\(Int(size))", AIAgentAvatarArtwork.image(emoji: emoji, palette: 0, shape: 0, size: size))
            }
            XCTAssertEqual(try avatar("\u{E000}", size: size), try avatar("✨", size: size))
            XCTAssertEqual(try avatar("", size: size), try avatar("🤖", size: size, drawsEmoji: false))
            XCTAssertNotEqual(try avatar("🇮🇹", size: size), try avatar("👨‍👩‍👧‍👦", size: size))
        }
    }

    func testRowsProfilesAndExportShareOneComposition() throws {
        for scale: CGFloat in [1, 2] {
            let profile = try loaded("agentAvatar:🦊:5:3:1", side: 96, scale: scale)
            XCTAssertEqual(try loaded("agentAvatar:🦊:5:3:2", side: 96, scale: scale), profile)
            XCTAssertEqual(profile, try avatar("🦊", palette: 5, shape: 3, size: 96 * scale))
            XCTAssertNotEqual(try loaded("agentAvatar:🦊:6:3:1", side: 96, scale: scale), profile)
            XCTAssertEqual(try loaded("agentAvatar:🦊:5:3:0", side: 96, scale: scale), try avatar("🦊", palette: 5, shape: 3, size: 96 * scale, drawsEmoji: false))
        }
        let png = try XCTUnwrap(AIAgentPeers.png(LocalAgentAvatar(emoji: "🦊", palette: 5, shape: 3)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let exported = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(exported.width, Int(AIAgentPeers.avatarSize))
        func rgba(_ image: CGImage) throws -> [UInt8] {
            [UInt8](try XCTUnwrap(PlatformImage(image).pixels(width: image.width, height: image.height, colorSpace: .sRGB)).premultipliedRGBA)
        }
        let original = try XCTUnwrap(AIAgentAvatarArtwork.image(emoji: "🦊", palette: 5, shape: 3, size: 160))
        XCTAssertLessThanOrEqual(zip(try rgba(exported), try rgba(original)).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
    }

    func testAgentArtworkIsTheSameByDayAndNight() throws {
        let state: [String: Value] = ["side": 80, "palette": 5, "shape": 3]
        for scale: CGFloat in [1, 2] {
            let day = try bytes(AIAgentAvatarArtwork.render(state, theme: .light, scale: scale))
            XCTAssertEqual(try bytes(AIAgentAvatarArtwork.render(state, theme: .dark, scale: scale)), day)
        }
    }

    func testBrandArtworkAndChatsIcon() throws {
        for (name, image) in [("logo", AIAssistantArtwork.dictatorLogo(size: 84)), ("mark", AIAssistantArtwork.monochromeMark(size: 160)),
                              ("badge", AIAssistantArtwork.badge(size: 18)), ("square", AIAssistantArtwork.badge(size: 160, cornerRadius: 0))] {
            XCTAssertNotNil(image, name)
            export(name, image)
        }
        XCTAssertEqual(AIAssistantArtwork.badge(size: 18)?.width, 36)
        let symbol = try XCTUnwrap(AIAssistantArtwork.badge(size: 12, cornerRadius: 0))
        let colors = LoomTheme(colors: ["accent": CGColor(red: 0, green: 0.4, blue: 1, alpha: 1), "accentText": CGColor(gray: 1, alpha: 1)], isDark: false)
        for auto in [false, true] {
            let state: [String: Value] = ["kind": .string("chats"), "auto": .bool(auto), "symbolWidth": .double(24), "symbolHeight": .double(18)]
            let icon = try XCTUnwrap(AIAgentAvatarArtwork.render(state, images: ["source": symbol], theme: colors, scale: 2))
            XCTAssertEqual(icon.width, auto ? 56 : 48)
            XCTAssertEqual(icon.height, auto ? 44 : 36)
            export(auto ? "chats-auto" : "chats-manual", icon)
            let night = LoomTheme(colors: ["accent": CGColor(red: 0.3, green: 0.7, blue: 1, alpha: 1), "accentText": CGColor(gray: 0, alpha: 1)], isDark: true)
            let dark = try XCTUnwrap(AIAgentAvatarArtwork.render(state, images: ["source": symbol], theme: night, scale: 2))
            XCTAssertEqual(try bytes(dark), try bytes(AIAgentAvatarArtwork.render(state, images: ["source": symbol], theme: night, scale: 2)))
            XCTAssertEqual(try bytes(dark) == bytes(icon), !auto)
            export(auto ? "chats-auto-night" : "chats-manual-night", dark)
        }
    }
}
