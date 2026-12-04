#if DEBUG
import Cocoa
import ObjectiveC

public enum ContentsColorSpaceAudit {
    private struct Entry {
        var count: Int = 0
        var bytes: Int = 0
    }

    private static let lock = NSLock()
    private static var installed = false
    private static var entries: [String: Entry] = [:]
    private static var seen = NSHashTable<AnyObject>.weakObjects()

    public static func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else {
            return
        }
        installed = true
        let selector = NSSelectorFromString("setContents:")
        guard let method = class_getInstanceMethod(CALayer.self, selector) else {
            return
        }
        typealias Setter = @convention(c) (CALayer, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let replacement: @convention(block) (CALayer, AnyObject?) -> Void = { layer, contents in
            if let contents, CFGetTypeID(contents) == CGImage.typeID {
                note(layer: layer, image: contents as! CGImage)
            }
            original(layer, selector, contents)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    private static func owner(of layer: CALayer) -> String {
        var current: CALayer? = layer
        while let candidate = current {
            if let view = candidate.delegate as? NSView {
                return String(describing: type(of: view)) + (candidate === layer ? "" : " > " + String(describing: type(of: layer)))
            }
            current = candidate.superlayer
        }
        return String(describing: type(of: layer))
    }

    private static func targetColorSpace(of layer: CALayer) -> CGColorSpace? {
        if Thread.isMainThread {
            var current: CALayer? = layer
            while let candidate = current {
                if let view = candidate.delegate as? NSView {
                    if let space = view.window?.colorSpace?.cgColorSpace {
                        return space
                    }
                    break
                }
                current = candidate.superlayer
            }
        }
        if let space = currentDisplayColorSpace() {
            return space
        }
        return WindowColorSpace.usesSRGB ? WindowColorSpace.sRGB : NSScreen.main?.colorSpace?.cgColorSpace
    }

    private static func note(layer: CALayer, image: CGImage) {
        guard image.width * image.height >= 64 * 64 else {
            return
        }
        guard let target = targetColorSpace(of: layer) else {
            return
        }
        if let space = image.colorSpace, CFEqual(space, target) {
            return
        }
        let name = image.colorSpace.flatMap { $0.name as String? } ?? (image.colorSpace == nil ? "none" : "unnamed")
        let key = "\(owner(of: layer)) \(image.width)x\(image.height) \(name)"
        lock.lock()
        defer { lock.unlock() }
        guard !seen.contains(image) else {
            return
        }
        seen.add(image)
        var entry = entries[key] ?? Entry()
        entry.count += 1
        entry.bytes += image.width * image.height * 8
        entries[key] = entry
    }

    public static func report(limit: Int = 40) -> String {
        lock.lock()
        let sorted = entries.sorted { $0.value.bytes > $1.value.bytes }
        lock.unlock()
        let total = sorted.reduce(0) { $0 + $1.value.bytes }
        var lines = [String(format: "images not in the display color space: %.1f MB of Core Animation copies (estimated, 8 bytes per pixel)", Double(total) / 1048576)]
        for (key, entry) in sorted.prefix(limit) {
            lines.append(String(format: "%7.2f MB x%-5d %@", Double(entry.bytes) / 1048576, entry.count, key))
        }
        return lines.joined(separator: "\n")
    }
}

@_cdecl("tg_contents_colorspace_audit_write")
public func contentsColorSpaceAuditWrite() {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("contents-colorspace-audit.txt")
    try? ContentsColorSpaceAudit.report(limit: 200).write(to: url, atomically: true, encoding: .utf8)
}
#endif
