import Cocoa
import LoomUI
import LoomNative
import TelegramCore

public final class LoomStickerFiles {
    public static let prefix = "sticker:"

    private var files: [Int64: TelegramMediaFile] = [:]

    public init() {}

    public static func name(_ file: TelegramMediaFile) -> String {
        prefix + String(file.fileId.id)
    }

    public static func fileId(_ name: String) -> Int64? {
        guard name.hasPrefix(prefix) else { return nil }
        let rest = name.dropFirst(prefix.count)
        return Int64(rest.prefix { $0 != ":" })
    }

    @discardableResult
    public func register(_ file: TelegramMediaFile) -> String {
        files[file.fileId.id] = file
        return Self.name(file)
    }

    public func file(_ name: String) -> TelegramMediaFile? {
        Self.fileId(name).flatMap { files[$0] }
    }

    public func file(id: Int64) -> TelegramMediaFile? {
        files[id]
    }

    public static func owner(of view: NSView) -> LoomStickerFiles? {
        var current: NSView? = view
        while let v = current {
            if let screen = LoomScreenController.owner(of: v) { return screen.stickerFiles }
            current = v.superview
        }
        return nil
    }
}

private final class LoomPopoverAnchor: Control {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public extension LoomView {
    func popoverAnchor(id: String) -> Control? {
        guard let element = element(id: id) else { return nil }
        let anchor: LoomPopoverAnchor
        if let current = subviews.first(where: { $0 is LoomPopoverAnchor }) as? LoomPopoverAnchor {
            anchor = current
        } else {
            anchor = LoomPopoverAnchor(frame: .zero)
            anchor.userInteractionEnabled = false
            anchor.setAccessibilityElement(false)
            addSubview(anchor)
        }
        let rect = rect(of: element)
        anchor.frame = NSMakeRect(rect.minX, rect.minY, max(1, rect.width), max(1, rect.height))
        return anchor
    }
}
