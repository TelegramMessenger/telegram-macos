import Foundation
import LoomCore
import LoomUI
import TelegramTheme
import PlatformServices

final class SceneSnapshots: LoomImageSource {
    private(set) var images: [String: LoomPixelImage] = [:]

    subscript(name: String) -> LoomPixelImage? {
        get { images[name] }
        set { images[name] = newValue }
    }

    func handles(_ name: String) -> Bool { images[name] != nil }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }
}

enum AppleChip {
    static let generation: Int = {
        #if arch(arm64) && canImport(Darwin)
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return 0 }
        var brand = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0) == 0 else { return 0 }
        let words = String(cString: brand).split(whereSeparator: { $0.isWhitespace })
        return words.first(where: { $0.first == "M" }).flatMap { Int($0.dropFirst()) } ?? 0
        #elseif !canImport(Darwin)
        return .max
        #else
        return 0
        #endif
    }()
}

enum SceneOverlay {
    static var isAvailable: Bool {
        #if arch(arm64) || !canImport(Darwin)
        return !Platform.current.accessibility.reduceMotion && LoomShaders.isAvailable
        #else
        return false
        #endif
    }

    static func host(_ id: String, state: [String: Value], in content: PlatformHost, scale: CGFloat, images: SceneSnapshots) -> LoomLayerHost? {
        guard let document = LoomArtwork.document(id, bundle: .module) else { return nil }
        let host = LoomArtwork.host(id, document: document, state: state, size: content.bounds.size, scale: scale, images: images)
        host.layer.zPosition = 10_000
        host.updateNow()
        return host
    }
}
