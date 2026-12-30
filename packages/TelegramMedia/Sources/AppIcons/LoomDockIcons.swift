import Foundation
import LoomCore
import SwiftSignalKit
import TelegramCore
import ImageDecodeXPC
import LoomUI

public final class LoomDockIcons {
    public static let prefix = "appearance.dock:"
    public var onChange: (() -> Void)?
    private var paths: [String: String] = [:]
    private var images: [String: LoomPixelImage] = [:]
    private var local: [String: Bool] = [:]
    private var watched = Set<String>()
    private var fetch = DisposableSet()
    private var status = DisposableSet()

    public init() {}

    deinit {
        fetch.dispose()
        status.dispose()
    }

    public static func id(_ icon: TelegramApplicationIcons.Icon, index: Int) -> String {
        icon.file.fileName ?? "\(index)"
    }

    public func isLocal(_ id: String) -> Bool {
        local[id] == true
    }

    public func watch(_ icon: TelegramApplicationIcons.Icon, id: String, engine: TelegramEngine) {
        guard watched.insert(id).inserted else { return }
        let resource = icon.file.resource, wrapped = EngineMediaResource(resource)
        fetch.add(engine.resources.fetch(reference: .media(media: AnyMediaReference.message(message: icon.reference, media: icon.file), resource: resource), userLocation: .other, userContentType: .other).start())
        status.add((engine.resources.status(resource: wrapped, approximateSynchronousValue: true) |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else { return }
            let isLocal: Bool
            if case .Local = status { isLocal = true } else { isLocal = false }
            let path = engine.resources.resourceStoragePath(resource: wrapped)
            if self.paths[id] != path {
                self.paths[id] = path
                self.images[id] = nil
            }
            if self.local[id] != isLocal {
                self.local[id] = isLocal
                self.onChange?()
            }
        }))
    }

    public func stopWatching() {
        fetch.dispose()
        status.dispose()
        fetch = DisposableSet()
        status = DisposableSet()
        watched.removeAll()
    }

    public func load(_ name: String, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            update(nil, false)
            return nil
        }
        let id = String(name.dropFirst(Self.prefix.count))
        if let image = images[id] {
            update(image, false)
            return nil
        }
        guard let path = paths[id] else {
            update(nil, false)
            return nil
        }
        var cancelled = false
        let disposable = (Signal<LoomPixelImage?, NoError> { subscriber in
            let data = EngineMediaBoxContent.read(path: path)
            let pixels = Int(ceil(60 * max(scale, 1)))
            let image = data.flatMap { data in
                isolatedIcnsRaster(data, identity: isolatedFileIdentity(URL(fileURLWithPath: path), count: data.count), pixels: pixels)?.cgImage
            }
            subscriber.putNext(image)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue).start(next: { [weak self] image in
            guard !cancelled else { return }
            if let image { self?.images[id] = image }
            update(image, true)
        })
        return LoomImageRequest {
            cancelled = true
            disposable.dispose()
        }
    }
}
