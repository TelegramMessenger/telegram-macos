import Cocoa
import LoomCore
import LoomUI
import TelegramTheme

final class ChatInputLoomImageMap: LoomImageSource {
    private static var counter = 0
    private let prefix: String
    private var images: [String: CGImage] = [:]

    init(prefix: String, unique: Bool = false) {
        if unique {
            ChatInputLoomImageMap.counter += 1
            self.prefix = "\(prefix).\(ChatInputLoomImageMap.counter):"
        } else {
            self.prefix = prefix.hasSuffix(":") ? prefix : prefix + ":"
        }
    }

    func replaceSlot(_ slot: String, _ image: CGImage?) -> Value {
        guard let image else { return .string("") }
        let slotPrefix = "\(prefix)\(slot):"
        let key = "\(slotPrefix)\(UInt(bitPattern: ObjectIdentifier(image).hashValue))"
        images = images.filter { !$0.key.hasPrefix(slotPrefix) || $0.key == key }
        images[key] = image
        return .string(key)
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadImage(_ name: String, size _: CGSize, scale _: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

enum ChatInputMetrics {
    static let inputSideInset: CGFloat = 12, inputBottomInset: CGFloat = 12
    static let attachButtonSize: CGFloat = 40
}

public func chatInputResolvedTheme(_ chatTheme: TelegramPresentationTheme?) -> TelegramPresentationTheme { chatTheme ?? theme }

func inCATransaction(animated: Bool = false, _ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(!animated)
    body()
    CATransaction.commit()
}

func inRunLoopTransaction(_ body: () -> Void) {
    CATransaction.setDisableActions(CATransaction.disableActions())
    body()
}

func loomD(_ value: CGFloat) -> Value { .double(Double(value)) }

open class ChatInputHostedView: LoomNativeControl {
    public var view: NSView
    public let followsAncestorMotion: Bool
    public init(_ view: NSView, followsAncestors: Bool = false) {
        self.view = view
        followsAncestorMotion = followsAncestors
    }
    public var followsAncestorOpacity: Bool { followsAncestorMotion }
    open func frame(for rect: CGRect) -> CGRect { rect }
    open func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
