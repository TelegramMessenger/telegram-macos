import Foundation
import LoomCore
import LoomUI
import TelegramUtils
import PlatformServices

public let menuIconSize = CGSize(width: 18, height: 18)

public final class MenuIconFrames {
    private var template: EmojiFirstFrameRequest?

    public init() {}

    public func resolve(_ name: String) -> FrameSourceResolved? {
        guard let sticker = LocalAnimatedSticker(rawValue: name) else { return nil }
        return FrameSourceResolved(descriptor: FrameSourceDescriptor(contentId: "menu/\(name)", tintable: true)) { done in
            done(sticker.data.map { FrameSourceLoaded(data: $0) })
            return nil
        }
    }

    public func registerNames(_ register: @escaping (String, CGSize, LoomPixelImage?) -> Void) {
        var icons = LocalAnimatedSticker.allCases.lazy.map(\.rawValue).filter { $0.hasPrefix("menu_") }.makeIterator()
        func next() {
            guard let name = icons.next() else { template = nil; return }
            template = EmojiFrames.firstFrame(key: "menu." + name, size: menuIconSize, scale: 2) { image in
                DispatchQueue.main.async {
                    register(name, menuIconSize, image)
                    next()
                }
            }
        }
        next()
    }
}
