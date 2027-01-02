import Foundation
import LoomApp
import LoomUI
import TelegramCore
import TelegramUtils

struct PeerMediaTabsGift: Equatable {
    let id: String
    let file: TelegramMediaFile

    static func == (lhs: PeerMediaTabsGift, rhs: PeerMediaTabsGift) -> Bool {
        lhs.id == rhs.id && lhs.file.fileId == rhs.file.fileId
    }
}

final class PeerMediaTabsImages: LoomImageSource {
    private static let prefix = "peerMediaTabs.gift:"
    private let account: Account?
    var files: [Int64: TelegramMediaFile] = [:]

    init(account: Account?) { self.account = account }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(Self.prefix.count).split(separator: ":")
        guard let account, let fileId = parts.first.flatMap({ Int64($0) }), let file = files[fileId] else {
            update(nil, true)
            return nil
        }
        guard let frames = EmojiFrames.register(file: file, engine: TelegramEngine(account: account)),
              let request = EmojiFrames.firstFrame(key: frames.key, size: size, scale: scale, completion: { update($0, true) }) else { return nil }
        return LoomImageRequest { request.cancel(); frames.cancel() }
    }
}
