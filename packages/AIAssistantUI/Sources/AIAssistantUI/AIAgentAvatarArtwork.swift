import PlatformServices
import Foundation
import LoomApp; import LoomCore
import LoomUI

enum AIAgentAvatarArtwork {
    private static let document: Document? = Bundle.module.url(forResource: "ai.artwork", withExtension: "loomb", subdirectory: "Loom")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? Document(data: $0, limits: .bundled) }

    static func image(emoji: String, palette: Int, shape: Int, size: CGFloat, drawsEmoji: Bool = true) -> LoomPixelImage? {
        let side = Value.int(Int(max(1, size.rounded(.up))))
        var state: [String: Value] = ["side": side, "palette": .int(palette), "shape": .int(shape)]
        var images: [String: LoomPixelImage] = [:]
        if drawsEmoji, let glyph = glyph(emoji), let picture = render(["kind": .string("glyph"), "side": side, "glyph": .string(glyph)]) {
            state["glyph"] = .string(glyph)
            images["glyph"] = picture
        }
        return render(state, images: images)
    }

    static func render(_ state: [String: Value], images: [String: LoomPixelImage] = [:], theme: LoomTheme = .light, scale: CGFloat = 1) -> LoomPixelImage? {
        guard let document, let space = LoomColorSpace(name: LoomColorSpace.sRGB) else { return nil }
        let ink = LoomContextInk(document: document, trust: .app)
        ink.prepare(state: state, size: CGSize(width: CGFloat.infinity, height: CGFloat.infinity), theme: theme, images: images)
        return ink.renderedImage(scale: scale, colorSpace: space)
    }

    private static func glyph(_ emoji: String) -> String? {
        emoji.first.map { Platform.current.fonts.typeface(named: "AppleColorEmoji", size: 100).renders(String($0)) ? String($0) : "✨" }
    }
}
