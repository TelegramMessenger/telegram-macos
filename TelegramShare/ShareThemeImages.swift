import CoreGraphics; import Foundation
import LoomCore
import LoomUI
import TelegramIconsTheme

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
    shareVectorTableImage(name) ?? LoomImage(named: name) ?? containingAppBundle.flatMap { LoomImage(named: name, in: $0) }
}
