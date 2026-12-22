import CoreGraphics
import CoreText
import Foundation
import LoomCore
import LoomUI

enum AIAgentAvatarArtwork {
    private static let document: Document? = Bundle.module.url(forResource: "ai.artwork", withExtension: "loomb", subdirectory: "Loom")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? Document(data: $0, limits: .bundled) }

    static func image(emoji: String, palette: Int, shape: Int, size: CGFloat, drawsEmoji: Bool = true) -> CGImage? {
        let side = Value.int(Int(max(1, size.rounded(.up))))
        var state: [String: Value] = ["side": side, "palette": .int(palette), "shape": .int(shape)]
        var images: [String: CGImage] = [:]
        if drawsEmoji, let glyph = glyph(emoji), let picture = render(["kind": .string("glyph"), "side": side, "glyph": .string(glyph)]) {
            state["glyph"] = .string(glyph)
            images["glyph"] = picture
        }
        return render(state, images: images)
    }

    static func render(_ state: [String: Value], images: [String: CGImage] = [:], theme: LoomTheme = .light, scale: CGFloat = 1) -> CGImage? {
        guard let document, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let ink = LoomContextInk(document: document, trust: .app)
        ink.prepare(state: state, size: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), theme: theme, images: images)
        return ink.renderedImage(scale: scale, colorSpace: space)
    }

    private static func glyph(_ emoji: String) -> String? {
        guard let first = emoji.first.map(String.init) else {
            return nil
        }
        let line = LoomCoreTextBackend.line(first, coreFont: CTFontCreateWithName("AppleColorEmoji" as CFString, 100, nil), ink: CGColor(gray: 1, alpha: 1))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let renders = !runs.isEmpty && runs.allSatisfy { run in
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else {
                return true
            }
            return CTFontCopyPostScriptName(value as! CTFont) as String != "LastResort"
        }
        return renders ? first : "✨"
    }
}
