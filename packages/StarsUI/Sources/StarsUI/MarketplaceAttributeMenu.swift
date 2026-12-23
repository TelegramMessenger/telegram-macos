import Foundation
import FoundationUtils; import Colors
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI
import InputDataUI

final class MarketplaceAttributeImages {
    private static let prefix = "marketplaceAttribute:"
    private static let side = CGSize(width: 18, height: 18)

    private let context: any AccountContextProtocol
    private var stickers: [String: (file: TelegramMediaFile, pattern: Bool)] = [:]

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func register(_ attribute: StarGift.UniqueGift.Attribute, id: String) -> String {
        switch attribute {
        case let .model(_, file, _, _): return register(file, id: id)
        case let .pattern(_, file, _): stickers[id] = (file, true)
        default: stickers[id] = nil
        }
        return Self.prefix + id
    }

    func register(_ file: TelegramMediaFile, id: String) -> String {
        stickers[id] = (file, false)
        return Self.prefix + id
    }

    func source(fallback: LoomImageSource? = nil) -> LoomImageSource {
        LoomChainedImageSource(.prefix(Self.prefix), fallback: fallback, fallbackOptions: .always) { [self] name, size, _, _, update in
            guard let (file, pattern) = stickers[String(name.dropFirst(Self.prefix.count))] else {
                update(nil, false)
                return nil
            }
            let side = size.width > 0 && size.height > 0 ? size : Self.side
            let aspectSize = file.dimensions?.size.aspectFitted(side) ?? side
            let signal = chatMessageAnimatedSticker(postbox: context.account.postbox, file: .standalone(media: file), small: false, scale: System.backingScale, size: aspectSize, fetched: true, thumbAtFrame: 0, isVideo: file.fileName == "webm-preview" || file.isVideoSticker)
            let arguments = TransformImageArguments(corners: .init(), imageSize: side, boundingSize: aspectSize, emptyColor: pattern ? .fill(theme.colors.text.cgColor) : nil)
            let images = signal |> map { $0.execute(arguments, $0.data)?.makeImage() } |> deliverOnMainQueue
            let disposable = images.start(next: { image in
                if let image { update(image, false) }
            })
            return LoomImageRequest { disposable.dispose() }
        }
    }

    static func backdropColors(_ attribute: StarGift.UniqueGift.Attribute) -> [PlatformColor]? {
        guard case let .backdrop(_, _, inner, outer, _, _, _) = attribute else { return nil }
        return [PlatformColor(UInt32(inner)), PlatformColor(UInt32(outer))]
    }
}
