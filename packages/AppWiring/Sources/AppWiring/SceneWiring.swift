import Foundation
import ImageDecodeXPC
import Loom3D
import LoomCore
import LoomUI
import ModelPreviewCore
import PlatformServices

public enum AppScenes {
    private static var pictures: [String: LoomPixelImage?] = [:]

    public static func install() { Loom3D.modelLoader = load }

    public static func load(_ name: String, completion: @escaping (Data?) -> Void) {
        guard ModelPreviewFormat.importExtensions.contains(name.pathWithSingleSlashes.pathExtension.lowercased()), let url = file(name) else { return completion(nil) }
        read(url, completion: completion)
    }

    public static func read(_ url: URL, completion: @escaping (Data?) -> Void) {
        ModelPreviewLoaders.system.importModel(path: url.path, fileExtension: url.pathExtension.lowercased()) { completion(try? $0.get()) }
    }

    static func picture(_ image: String) -> LoomPixelImage? {
        let name = String(image.dropFirst("resource:".count))
        if let picture = LoomImage(named: name)?.cgImage { return picture }
        guard Thread.isMainThread, let url = file(name) else { return nil }
        if let known = pictures[name] { return known }
        pictures[name] = .some(nil)
        LoomImageNames.watch(image)
        isolatedImage(contentsOf: url) {
            pictures[name] = $0
            LoomImageNames.invalidate([image])
        }
        return nil
    }

    private static func file(_ name: String) -> URL? {
        guard !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else { return nil }
        return Bundle.main.url(forResource: name, withExtension: nil)?.resolvingSymlinksInPath()
    }
}
