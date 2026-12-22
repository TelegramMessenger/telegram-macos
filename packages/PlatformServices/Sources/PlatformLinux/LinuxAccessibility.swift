import Foundation
import PlatformServices

public protocol LinuxAccessible: AnyObject {
    var frame: CGRect { get }
    var role: LinuxAccessibleRole { get }
    var accessibleName: String { get }
    var accessibleChildren: [LinuxAccessible] { get }
}

public enum LinuxAccessibleRole { case container, control, image, text }

public protocol LinuxAccessibilityHost: AnyObject {
    var reduceMotion: Bool { get }
    var reduceTransparency: Bool { get }
    var rightToLeft: Bool { get }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class LinuxAccessibility: PlatformAccessibility {
    private let host: LinuxAccessibilityHost
    private let lock = NSLock()
    private var screenReader = false
    private var switchControl = false
    private var observers: [UUID: () -> Void] = [:]

    public init(host: LinuxAccessibilityHost) { self.host = host }

    public var reduceMotion: Bool { host.reduceMotion }
    public var reduceTransparency: Bool { host.reduceTransparency }
    public var voiceOverEnabled: Bool { lock.withLock { screenReader } }
    public var switchControlEnabled: Bool { lock.withLock { switchControl } }

    public func updateAssistiveTechnology(screenReader: Bool, switchControl: Bool) {
        let ids = lock.withLock { () -> [UUID] in
            guard self.screenReader != screenReader || self.switchControl != switchControl else { return [] }
            self.screenReader = screenReader
            self.switchControl = switchControl
            return Array(observers.keys)
        }
        for id in ids { lock.withLock { observers[id] }?() }
    }

    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        lock.withLock { observers[id] = handler }
        return PlatformBlockObservation { [weak self] in
            guard let self else { return }
            let removed = self.lock.withLock { self.observers.removeValue(forKey: id) }
            withExtendedLifetime(removed) {}
        }
    }

    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        host.observeDisplayOptions(handler)
    }

    public func announce(_ text: String) {
        guard voiceOverEnabled, !text.utf8.contains(0), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        host.announce(text)
    }

    public func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] {
        guard let header else { return children }
        var row = header.items
        var body: [Any] = []
        for child in children {
            if let frame = (child as? LinuxAccessible)?.frame, frame.height > 0,
               frame.height <= header.frame.height + 4, frame.midY >= header.frame.minY, frame.midY <= header.frame.maxY {
                row.append(child)
            } else {
                body.append(child)
            }
        }
        let rtl = host.rightToLeft
        func position(_ item: Any) -> CGFloat {
            guard let frame = (item as? LinuxAccessible)?.frame else { return 0 }
            let x = rtl ? -frame.maxX : frame.minX
            return x.isFinite ? x : 0
        }
        return row.sorted { position($0) < position($1) } + body
    }

    public func audit(_ root: AnyObject) -> [String] {
        guard let root = root as? LinuxAccessible else { return [] }
        var visited = Set<ObjectIdentifier>()
        var issues: [String] = []
        var remaining = 4096
        func visit(_ node: LinuxAccessible, path: String, depth: Int) {
            remaining -= 1
            guard visited.insert(ObjectIdentifier(node)).inserted else { return }
            if node.accessibleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                switch node.role {
                case .control: issues.append("unlabeledControl: " + path)
                case .image: issues.append("unlabeledImage: " + path)
                case .text: issues.append("emptyText: " + path)
                case .container: break
                }
            }
            guard depth < 63 else { return }
            for (index, child) in node.accessibleChildren.enumerated() {
                guard remaining > 0 else { break }
                visit(child, path: "\(path)/\(index)", depth: depth + 1)
            }
        }
        visit(root, path: "root", depth: 0)
        return issues
    }
}
