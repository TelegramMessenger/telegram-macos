import Foundation
import LoomCore
import ImageDecodeXPC
import InputDataUI
import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramContext

struct WalletDecodedAppIcon: Equatable {
    let data: Data
    let image: LoomPixelImage

    static func == (lhs: WalletDecodedAppIcon, rhs: WalletDecodedAppIcon) -> Bool {
        return lhs.data == rhs.data
    }
}

func walletFetchAppIcon(context: any AccountContextProtocol, icon: WalletTonConnectIcon?) -> Signal<WalletDecodedAppIcon?, NoError> {
    guard let icon, icon.size > 0, icon.size <= 2 * 1024 * 1024, icon.mimeType.lowercased().hasPrefix("image/") else {
        return .single(nil)
    }
    let mediaBox = context.account.postbox.mediaBox
    let resource = WebFileReferenceMediaResource(url: icon.url, size: Int64(icon.size), accessHash: icon.accessHash)
    let data = mediaBox.resourceData(resource)
    |> filter { $0.complete }
    |> take(1)
    |> deliverOn(Queue(queue: ImageDecodeClient.synchronousQueue))
    |> map { data -> WalletDecodedAppIcon? in
        guard let value = data.read(), value.count <= 2 * 1024 * 1024, let image = isolatedCGImage(data: value, maxPixelSize: 256) else {
            return nil
        }
        return WalletDecodedAppIcon(data: value, image: image)
    }
    return Signal { subscriber in
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .image, reference: .standalone(resource: resource), statsCategory: .image).start()
        let load = data.start(next: { subscriber.putNext($0) }, completed: { subscriber.putCompletion() })
        return ActionDisposable {
            fetch.dispose()
            load.dispose()
        }
    }
}

public final class WalletAppIcons: LoomBoundLibrary {
    private let images = LoomImagePipeline()
    private let operation = MetaDisposable()
    private let loaded = ValuePromise<Set<String>>([], ignoreRepeated: true)
    private var files: [Int64: WalletTonConnectIcon] = [:]
    private var cache: [String: LoomPixelImage] = [:]

    public var binding: (update: ([Int64: WalletTonConnectIcon]) -> Void, loaded: Signal<Set<String>, NoError>, operation: MetaDisposable) {
        ({ [weak self] files in
            guard let self, self.files != files else { return }
            self.files = files
            let active = Set(files.values.map(\.url))
            cache = cache.filter { active.contains($0.key) }
            loaded.set(Set(cache.keys))
        }, loaded.get(), operation)
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        images.register("walletApp:") { [weak self] name, _, _, deliver in
            let parts = name.split(separator: ":")
            guard let self, parts.count == 3, let id = Int64(parts[1]), let file = files[id], Double(parts[2]) != nil else {
                deliver(nil, true)
                return nil
            }
            if let image = cache[file.url] {
                deliver(image, true)
                return nil
            }
            deliver(nil, false)
            return (walletFetchAppIcon(context: context, icon: file) |> deliverOnMainQueue).start(next: { [weak self] decoded in
                guard let self, files[id] == file else { return deliver(nil, true) }
                cache[file.url] = decoded?.image
                deliver(decoded?.image, true)
                loaded.set(Set(cache.keys))
            }).dispose
        }
    }

    deinit { operation.dispose() }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }
}
