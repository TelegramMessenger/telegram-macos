import CoreGraphics
import Foundation
import LoomCore
import ImageIO

public enum AIAssistantArtwork {
    private static func composed(_ kind: String, resource: String, size: CGFloat) -> CGImage? {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return AIAgentAvatarArtwork.render(["kind": .string(kind), "side": .int(Int(size * 2))], images: ["source": image])
    }

    public static func dictatorLogo(size: CGFloat) -> CGImage? {
        composed("logo", resource: "DictatorLogo", size: size)
    }

    public static func monochromeMark(size: CGFloat) -> CGImage? {
        composed("mark", resource: "DictatorMark", size: size)
    }

    public static func badge(size: CGFloat, cornerRadius: CGFloat? = nil) -> CGImage? {
        AIAgentAvatarArtwork.render(["kind": .string("badge"), "side": .double(Double(size)), "corner": .double(Double(cornerRadius ?? size / 2))], scale: 2)
    }
}
