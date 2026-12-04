import Cocoa
import InputDataUI
import LocalAgent
import TelegramContext
import TGUIKit

public enum DictatorReleaseLink {
    public static var open: ((any AccountContextProtocol, String) -> Void)?
}

public enum DictatorArtwork {
    private static let lock = NSLock()
    private static var cache: [String: CGImage] = [:]
    private static var lookup: (at: CFAbsoluteTime, url: URL?)?

    private static func installed() -> URL? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if let lookup, now - lookup.at < 3 {
            lock.unlock()
            return lookup.url
        }
        lock.unlock()
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: DictatorInstall.bundleIdentifier)
        lock.lock()
        lookup = (now, url)
        lock.unlock()
        return url
    }

    public static func icon(size: CGFloat, flipped: Bool = false) -> CGImage? {
        let installed = installed()
        let key = "\(installed?.path ?? "bundled")|\(size)|\(flipped)"
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        if let cached {
            return cached
        }
        guard let source = installed.map({ NSWorkspace.shared.icon(forFile: $0.path) }) ?? NSImage(named: "DictatorAppIcon") else {
            return AIAssistantArtwork.badge(size: size, cornerRadius: size / 4)
        }
        let composed = NSImage(size: NSMakeSize(size, size), flipped: false) { rect in
            let radius = size * 0.225
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            let grow = size * (1024.0 / 824.0 - 1) / 2
            source.draw(in: rect.insetBy(dx: -grow, dy: -grow), from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        let image = composed.precomposed(flipVertical: flipped)
        lock.lock()
        if cache.count > 8 {
            cache.removeAll()
        }
        cache[key] = image
        lock.unlock()
        return image
    }
}

public func DictatorModalController(context: any AccountContextProtocol) -> ModalViewController? {
    guard DictatorInstaller.runsOnThisMac, let environment = (context as? LoomUIContextProviding)?.loomUI,
          let controller = LoomScreens.make(
            .bundled(id: "ai.dictator", bundle: .module),
            environment: environment,
            account: context,
            libraries: DictatorLoomLibrary.make(context: context),
            images: DictatorLoomLibrary.images(fallback: (context as? LoomUIContextProviding)?.loomImages)
          ) as? LoomModalController else { return nil }
    AIAssistantProtectedScreens.protect(controller)
    AIAssistantProtectedScreens.protect(controller.screen)
    return controller
}
