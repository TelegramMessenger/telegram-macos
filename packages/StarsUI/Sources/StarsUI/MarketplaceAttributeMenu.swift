import Foundation
import FoundationUtils; import Colors
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramMediaImages
import TelegramTheme
import LoomApp
import LoomTelegram
import InputDataUI

final class MarketplaceAttributeImages {
    static let prefix = "marketplaceAttribute:"
    private static let side = CGSize(width: 18, height: 18)

    private let context: any AccountContextProtocol
    var collections: [String: TelegramMediaFile] = [:]

    init(context: any AccountContextProtocol) {
        self.context = context
    }

    func source(_ attributes: [String: StarGift.UniqueGift.Attribute]? = nil, fallback: LoomImageSource? = nil) -> LoomImageSource {
        LoomChainedImageSource(.prefix(Self.prefix), fallback: fallback) { [self, catalog = attributes == nil ? nil : collections] name, size, _, _, update in
            let id = String(name.dropFirst(Self.prefix.count))
            let attribute = attributes?[id]
            guard let file = attribute?.file ?? (catalog ?? collections)[id] else {
                update(nil, false)
                return nil
            }
            let side = size.width > 0 && size.height > 0 ? size : Self.side
            let aspectSize = file.dimensions?.size.aspectFitted(side) ?? side
            let signal = LoomMessageImages.stillSticker(account: context.account, reference: .standalone(media: file), scale: System.backingScale, pixels: Int(max(side.width, side.height).rounded(.up)) * 2).signal
            let ink = attribute?.attributeType == .pattern ? theme.colors.text.cgColor : nil
            let images = signal |> map { $0.execute(.init(corners: .init(), imageSize: side, boundingSize: aspectSize, emptyColor: ink.map { .fill($0) }), $0.data)?.makeImage() } |> deliverOnMainQueue
            let disposable = images.start(next: { image in
                if let image { update(image, false) }
            })
            return LoomImageRequest { disposable.dispose() }
        }
    }

    static func backdropColors(_ attribute: StarGift.UniqueGift.Attribute?) -> Value? {
        guard case let .backdrop(_, _, inner, outer, _, _, _) = attribute else { return nil }
        return .list([inner, outer].map { .string(LoomColorHex.clampedSRGB(PlatformColor(UInt32($0)))) })
    }
}
