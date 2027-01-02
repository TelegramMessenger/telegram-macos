import Foundation; import PlatformServices
import LoomApp
import InputDataUI

final class ChatInputLoomImageMap: LoomImageSource {
    private static var counter = 0
    private let prefix: String
    private var images: [String: LoomPixelImage] = [:]

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatInputLoomImageMap.counter += 1
            self.prefix = "\(prefix).\(ChatInputLoomImageMap.counter):"
        } else {
            self.prefix = prefix + ":"
        }
    }

    func replaceSlot(_ slot: String, _ image: LoomPixelImage) -> Value {
        let slotPrefix = "\(prefix)\(slot):"
        let key = "\(slotPrefix)\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        if images[key] === image { return .string(key) }
        if let old = images.keys.first(where: { $0.hasPrefix(slotPrefix) }) { images.removeValue(forKey: old) }
        images[key] = image
        return .string(key)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

func inCATransaction(animated: Bool = false, _ body: () -> Void) {
    Platform.current.compositor.batch(animated: animated, body)
}

func loomD(_ value: CGFloat) -> Value { .double(Double(value)) }
