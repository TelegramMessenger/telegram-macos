import Foundation
import InlineStickerLayer
import SwiftSignalKit
import LoomCore
import LoomTelegram
import LoomUI
import PeerInfoRules
import TelegramCore

struct PeerMediaTabsGift: Equatable {
    let id: String
    let file: TelegramMediaFile

    static func == (lhs: PeerMediaTabsGift, rhs: PeerMediaTabsGift) -> Bool {
        lhs.id == rhs.id && lhs.file.fileId == rhs.file.fileId
    }
}

final class PeerMediaTabState {
    private let tabs: ValuePromise<Value>
    private let position = ValuePromise<Value>(.null)
    let images: PeerMediaTabsImages
    var select: ((Int) -> Void)?
    var setMain: ((Int) -> Void)?

    init(account: Account?, facts: PeerMediaTabsFacts) {
        tabs = ValuePromise(facts.value, ignoreRepeated: true)
        images = PeerMediaTabsImages(account: account)
    }

    lazy var libraries = LoomTelegramLibraries.sectionControls(
        tabs: { [tabs] in tabs.get().start(next: $0).dispose },
        position: { [position] in position.get().start(next: $0).dispose },
        select: { [weak self] in self?.select?($0) },
        setMain: { [weak self] in self?.setMain?($0) }
    )

    func publish(_ facts: PeerMediaTabsFacts) { tabs.set(facts.value) }

    func publish(position: CGFloat?, animated: Bool) {
        position.map { self.position.set(.record(["value": .double(Double($0)), "animated": .bool(animated)])) } ?? self.position.set(.null)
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
