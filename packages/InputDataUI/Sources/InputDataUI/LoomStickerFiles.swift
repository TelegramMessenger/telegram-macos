import Cocoa
import LoomUI
import TelegramCore

public final class LoomStickerFiles {
    public static let prefix = "sticker:"

    private var files: [Int64: TelegramMediaFile] = [:]

    public init() {}

    public static func name(_ file: TelegramMediaFile) -> String { prefix + String(file.fileId.id) }

    public static func fileId(_ name: String) -> Int64? {
        guard name.hasPrefix(prefix) else { return nil }
        return Int64(name.dropFirst(prefix.count).prefix { $0 != ":" })
    }

    @discardableResult
    public func register(_ file: TelegramMediaFile) -> String {
        files[file.fileId.id] = file
        return Self.name(file)
    }

    public func file(_ name: String) -> TelegramMediaFile? { Self.fileId(name).flatMap { files[$0] } }

    public func file(id: Int64) -> TelegramMediaFile? { files[id] }

    public static func owner(of view: NSView) -> LoomStickerFiles? {
        var current: NSView? = view
        while let v = current {
            if v is LoomView, let screen = LoomScreenController.owner(of: v) { return screen.stickerFiles }
            current = v.superview
        }
        return nil
    }
}

public extension LoomView {
    func popoverAnchor(id: String, slot: String = "") -> LoomPresentationHost? {
        guard let element = element(id: id) else { return nil }
        let rect = rect(of: element)
        return popoverAnchor(frame: NSMakeRect(rect.minX, rect.minY, max(1, rect.width), max(1, rect.height)), slot: slot)
    }

    func popoverAnchor(frame: CGRect, slot: String) -> LoomPresentationHost {
        let key = NSUserInterfaceItemIdentifier("popover:" + slot)
        if let anchor = subviews.first(where: { $0.identifier == key }) as? LoomPresentationHost {
            anchor.frame = frame
            return anchor
        }
        let anchor = LoomPresentationHost(frame: frame)
        anchor.identifier = key
        addSubview(anchor)
        return anchor
    }
}
