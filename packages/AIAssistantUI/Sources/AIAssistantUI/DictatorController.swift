import Cocoa
import InputDataUI
import LocalAgent
import TelegramContext
import LoomUI
import PlatformServices

public enum DictatorReleaseLink {
    public static var open: ((any AccountContextProtocol, String) -> Void)?
}

public enum DictatorArtwork {
    private static let lock = NSLock()
    private static var lookup: (at: CFAbsoluteTime, url: URL?)?

    private static func installed() -> URL? {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        if let lookup, now - lookup.at < 3 {
            lock.unlock()
            return lookup.url
        }
        lock.unlock()
        let url = Platform.current.workspace.urlForApplication(withBundleIdentifier: DictatorInstall.bundleIdentifier)
        lock.lock()
        lookup = (now, url)
        lock.unlock()
        return url
    }

    public static func icon(size: CGFloat, flipped: Bool = false) -> CGImage? {
        let iconSize = CGSize(width: 1024, height: 1024)
        let source: CGImage?
        if let installed = installed(), let image = Platform.current.workspace.iconImage(forFile: installed.path, pixelSize: iconSize)?.cgImage {
            source = image
        } else if let bundled = NSImage(named: "DictatorAppIcon") {
            var rect = CGRect(origin: .zero, size: CGSize(width: size, height: size))
            source = bundled.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        } else {
            return AIAssistantArtwork.badge(size: size, cornerRadius: size / 4)
        }
        guard let source else {
            return AIAssistantArtwork.badge(size: size, cornerRadius: size / 4)
        }
        return flipped ? LoomImage(source, size: CGSize(width: size, height: size)).precomposed(flipVertical: true) : source
    }

    static func images(fallback: LoomImageSource?) -> LoomImageSource {
        LoomChainedImageSource(.exact("dictator:artwork"), fallback: fallback, fallbackOptions: .always) { _, _, _, _, update in
            update(DictatorArtwork.icon(size: 80), false)
            return nil
        }
    }
}

final class DictatorScreen: LoomBoundLibrary {
    private let images: LoomImageSource

    init?(_ arguments: LoomScreenArguments) {
        guard DictatorInstaller.runsOnThisMac, let provider = arguments.context as? LoomUIContextProviding else { return nil }
        images = DictatorArtwork.images(fallback: provider.loomImages)
    }

    func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }
}
