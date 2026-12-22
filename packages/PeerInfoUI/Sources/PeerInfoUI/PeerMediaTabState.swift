import Foundation
import InlineStickerLayer
import SwiftSignalKit
import LoomCore
import LoomTelegram
import LoomUI
import TelegramCore

struct PeerMediaTabsGift: Equatable {
    let id: String
    let file: TelegramMediaFile

    static func == (lhs: PeerMediaTabsGift, rhs: PeerMediaTabsGift) -> Bool {
        lhs.id == rhs.id && lhs.file.fileId == rhs.file.fileId
    }
}

struct PeerMediaTabsFacts: Equatable {
    var titles: [String] = []
    var selected = 0
    var label = ""
    var gifts: [PeerMediaTabsGift] = []
    var giftTab: Int?
    var tint: String?
    var inContent = true
    var maxWidth: CGFloat = 0
    var main: [Bool] = []
    var own = false
    var canEdit = false
    var edge: Value = .null
    var accountCounts: Value = .null

    var value: Value {
        .record([
            "titles": .list(titles.map { .string($0) }),
            "selected": .int(selected),
            "label": .string(label),
            "gifts": .list(gifts.map { .record(["id": .string($0.id), "file": .string(String($0.file.fileId.id))]) }),
            "giftTab": .int(giftTab ?? -1),
            "tint": tint.map(Value.string) ?? .null,
            "inContent": .bool(inContent),
            "maxWidth": .double(Double(maxWidth)),
            "main": .list(main.map { .bool($0) }),
            "own": .bool(own), "canEdit": .bool(canEdit), "edge": edge, "accountCounts": accountCounts,
        ])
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

    func publish(_ facts: PeerMediaTabsFacts) {
        images.files = Dictionary(facts.gifts.map { ($0.file.fileId.id, $0.file) }, uniquingKeysWith: { first, _ in first })
        tabs.set(facts.value)
    }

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
