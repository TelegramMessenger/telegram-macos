import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension Value {
    static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
}

private final class ClientStickerSet: LoomAppDataBackend {
    let hub = LoomAppDataHub()
    private let account: ClientAccount
    private let name: String
    private let emoji: Bool
    private var loaded: (id: String, kind: String)?
    private(set) var files: [String: TelegramMediaFile] = [:]
    private lazy var sets = LoomStickerSets(([.name(name)], emoji, { (false, nil, false) },
        { [weak self] in self?.files = $0 }, { NSObject() },
        { [weak self] _, _, _ in self?.account.pages?.unavailable() },
        { [weak self] _, _, _, _ in self?.account.pages?.unavailable() }))

    init(_ account: ClientAccount, name: String, emoji: Bool) {
        (self.account, self.name, self.emoji) = (account, name, emoji)
    }

    func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }
    func present(_ native: Any, for call: LoomCall) { account.present(native, for: call) }

    func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        switch request.fields {
        case .setContents:
            return sets.start(account.engine, request) { [weak self] update in
                let pack = update.value.fields?["packs"]?.asList?.first?.fields
                if let id = pack?["id"]?.asString, let kind = pack?["kind"]?.asString { self?.loaded = (id, kind) }
                else { self?.loaded = nil }
                emit(update)
            }
        case .loadSets, .composer: return sets.start(account.engine, request, emit)
        default: return account.start(request, emit)
        }
    }

    func perform(_ request: LoomActionRequest, _ call: LoomCall) {
        switch request.fields {
        case .installSets: sets.perform(account.engine, request, call)
        default: account.perform(request, call)
        }
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) {
        switch request.fields {
        case let .removeStickerPack(kind, key, archive):
            guard let id = Int64(key), loaded?.id == key, loaded?.kind == kind else { return call.fail("invalid") }
            let namespace = kind == "emoji" ? Namespaces.ItemCollection.CloudEmojiPacks : kind == "masks" ? Namespaces.ItemCollection.CloudMaskPacks : Namespaces.ItemCollection.CloudStickerPacks
            let operation = account.engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: namespace, id: id), option: archive == true ? .archive : .delete)
            _ = (operation |> deliverOnMainQueue).start(completed: { call.reply(.null) })
        default: account.write(request, call)
        }
    }
}

extension ClientPages {
    func showStickerSet(_ name: String, emoji: Bool, media: ClientMedia) {
        let backend = ClientStickerSet(account, name: name, emoji: emoji)
        guard let screen = make("stickers.set", ["emoji": .bool(emoji), "linkPrefix": "https://t.me/"], backend: backend) else { return unavailable() }
        screen.draw { key, canvas, rect in
            guard let file = backend.files[key] else { return false }
            return media.drawSticker(file, canvas, rect)
        }
        show(screen, size: CGSize(width: 350, height: 400), isAbove: true)
    }
}
