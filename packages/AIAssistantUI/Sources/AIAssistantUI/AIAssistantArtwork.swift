import InputDataUI
import Foundation
import LoomApp

public enum AIAssistantArtwork {
    private static func composed(_ kind: String, resource: String, size: CGFloat) -> LoomPixelImage? {
        guard let url = Bundle.module.url(forResource: resource, withExtension: "png"),
              let data = try? Data(contentsOf: url), let image = LoomImage(data: data)?.cgImage else {
            return nil
        }
        return AIAgentAvatarArtwork.render(["kind": .string(kind), "side": .int(Int(size * 2))], images: ["source": image])
    }

    public static func dictatorLogo(size: CGFloat) -> LoomPixelImage? {
        composed("logo", resource: "DictatorLogo", size: size)
    }

    public static func monochromeMark(size: CGFloat) -> LoomPixelImage? {
        composed("mark", resource: "DictatorMark", size: size)
    }

    public static func badge(size: CGFloat, cornerRadius: CGFloat? = nil) -> LoomPixelImage? {
        AIAgentAvatarArtwork.render(["kind": .string("badge"), "side": .double(Double(size)), "corner": .double(Double(cornerRadius ?? size / 2))], scale: 2)
    }
}
