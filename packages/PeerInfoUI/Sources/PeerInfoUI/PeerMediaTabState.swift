import Foundation
import InlineStickerLayer
import LoomCore
import LoomUI
import TelegramCore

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

    func loadImage(_ name: String, size: CGSize, scale _: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(Self.prefix.count).split(separator: ":")
        guard let account, let fileId = parts.first.flatMap({ Int64($0) }), let file = files[fileId] else {
            update(nil, true)
            return nil
        }
        var sticker: InlineStickerItemLayer? = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .playCount(1), contentDidUpdate: { image in
            update(image, false)
        })
        sticker?.isPlayable = true
        return LoomImageRequest {
            sticker = nil
        }
    }
}
