import Foundation
import LoomCore
import LoomUI

final class ChatLoomImageMap: LoomImageSource {
    private static var counter = 0
    let prefix: String
    var images: [String: LoomPixelImage] = [:]

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatLoomImageMap.counter += 1
            self.prefix = "\(prefix).\(ChatLoomImageMap.counter):"
        } else {
            self.prefix = prefix.hasSuffix(":") ? prefix : prefix + ":"
        }
    }

    func name(_ slot: String, _ image: LoomPixelImage?) -> String {
        guard let image else { return "" }
        let key = "\(prefix)\(slot):\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        images[key] = image
        return key
    }

    func keep(_ names: Set<String>) {
        images = images.filter { names.contains($0.key) }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}
