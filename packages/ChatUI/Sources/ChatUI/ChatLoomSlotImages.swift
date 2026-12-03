import CoreGraphics
import LoomCore
import LoomUI

final class ChatLoomImageMap: LoomImageSource {
    private static var counter = 0
    let prefix: String
    var images: [String: CGImage] = [:]

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatLoomImageMap.counter += 1
            self.prefix = "\(prefix).\(ChatLoomImageMap.counter):"
        } else {
            self.prefix = prefix.hasSuffix(":") ? prefix : prefix + ":"
        }
    }

    func name(_ slot: String, _ image: CGImage?) -> String {
        guard let image else { return "" }
        let key = "\(prefix)\(slot):\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        images[key] = image
        return key
    }

    func replaceSlot(_ slot: String, _ image: CGImage?) -> Value {
        guard let image else { return .string("") }
        let slotPrefix = "\(prefix)\(slot):"
        let key = "\(slotPrefix)\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        images = images.filter { !$0.key.hasPrefix(slotPrefix) || $0.key == key }
        images[key] = image
        return .string(key)
    }

    func keep(_ names: Set<String>) {
        images = images.filter { names.contains($0.key) }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

final class ChatLoomSingleImage: LoomImageSource {
    private static var counter = 0
    let prefix: String
    private let exactMatch: Bool
    var image: CGImage?

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatLoomSingleImage.counter += 1
            self.prefix = "\(prefix).\(ChatLoomSingleImage.counter):"
        } else {
            self.prefix = prefix
        }
        self.exactMatch = false
    }

    init(exact name: String) {
        self.prefix = name
        self.exactMatch = true
    }

    func identityKey(for image: CGImage?) -> String {
        image.map { prefix + "\(UInt(bitPattern: ObjectIdentifier($0).hashValue))" } ?? ""
    }

    func handles(_ name: String) -> Bool {
        exactMatch ? name == prefix : name.hasPrefix(prefix)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(image, false)
        return nil
    }
}
