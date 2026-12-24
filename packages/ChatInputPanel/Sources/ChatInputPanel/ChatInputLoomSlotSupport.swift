import Foundation; import PlatformServices
import LoomCore
import LoomUI
import TelegramTheme

final class ChatInputLoomImageMap: LoomImageSource {
    private static var counter = 0
    private let prefix: String
    private var images: [String: LoomPixelImage] = [:]

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatInputLoomImageMap.counter += 1
            self.prefix = "\(prefix).\(ChatInputLoomImageMap.counter):"
        } else {
            self.prefix = prefix.hasSuffix(":") ? prefix : prefix + ":"
        }
    }

    func replaceSlot(_ slot: String, _ image: LoomPixelImage?) -> Value {
        guard let image else { return .string("") }
        let slotPrefix = "\(prefix)\(slot):"
        let key = "\(slotPrefix)\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        images = images.filter { !$0.key.hasPrefix(slotPrefix) || $0.key == key }
        images[key] = image
        return .string(key)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

enum ChatInputMetrics {
    static let inputSideInset: CGFloat = 12, inputBottomInset: CGFloat = 12
}

public func chatInputResolvedTheme(_ chatTheme: TelegramPresentationTheme?) -> TelegramPresentationTheme { chatTheme ?? theme }

func inCATransaction(animated: Bool = false, _ body: () -> Void) {
    Platform.current.compositor.batch(animated: animated, body)
}

func inRunLoopTransaction(_ body: () -> Void) {
    Platform.current.compositor.openImplicit()
    body()
}

func loomD(_ value: CGFloat) -> Value { .double(Double(value)) }
