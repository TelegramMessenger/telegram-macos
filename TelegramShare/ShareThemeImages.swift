import CoreGraphics; import Foundation
import LoomCore
import LoomUI
import TelegramIconsTheme

func shareThemeHookImage(_ image: TelegramThemeImage) -> LoomImage {
    shareNamedImage(image.rawValue) ?? shareThemeFallbackImage(image.rawValue)
}

private let containingAppBundle: Bundle? = {
    let appex = Bundle.main.bundleURL
    guard appex.pathExtension == "appex" else {
        return nil
    }
    return Bundle(url: appex.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
}()

private let shareVectorIcons: LoomVectorTable? = {
    guard let resources = containingAppBundle?.resourceURL, let bundle = Bundle(url: resources.appendingPathComponent("TelegramTheme_TelegramTheme.bundle")), let url = bundle.url(forResource: "icons", withExtension: "lvt", subdirectory: "Icons"), let data = try? Data(contentsOf: url) else {
        return nil
    }
    return try? LoomVectorTable(bytes: [UInt8](data))
}()

private let shareVectorImagesLock = NSLock()
private var shareVectorImages: [String: LoomImage] = [:]

private func shareVectorTableImage(_ name: String) -> LoomImage? {
    shareVectorImagesLock.lock()
    defer { shareVectorImagesLock.unlock() }
    if let image = shareVectorImages[name] {
        return image
    }
    guard let table = shareVectorIcons, let vector = table.vector(named: name), let image = LoomImage(vector: vector, scaling: table.scaling(named: name) ?? .vector) else {
        return nil
    }
    shareVectorImages[name] = image
    return image
}

func shareNamedImage(_ name: String) -> LoomImage? {
    shareVectorTableImage(name) ?? LoomImage(named: name)
}

private func shareThemeFallbackImage(_ name: String) -> LoomImage {
    if let bundle = containingAppBundle, let image = LoomImage(named: name, in: bundle), image.cgImage != nil { return image }
    return LoomImage(CGContext.bitmap(size: CGSize(width: 1, height: 1), scale: 1, clear: true).makeImage()!)
}
