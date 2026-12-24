import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

final class ClientStorage {
    final class Place {
        let peerId: PeerId?
        let tag: String?
        let outer: Place?
        weak var opener: Place?
        weak var screen: Screen?
        var tabs: [String: Screen] = [:]
        var messages: [String: Message] = [:]
        var stills: [String: ClientSharedStill] = [:]

        init(peerId: PeerId? = nil, tag: String? = nil, outer: Place? = nil, opener: Place? = nil) { (self.peerId, self.tag, self.outer, self.opener) = (peerId, tag, outer, opener) }

        var key: ObjectIdentifier { ObjectIdentifier(outer ?? self) }
    }

    private final class Backend: LoomAppDataBackend {
        let hub = LoomAppDataHub()
        private let backend: LoomAppDataAccountBackend
        private let account: ClientAccount

        init(_ backend: LoomAppDataAccountBackend, _ account: ClientAccount) { (self.backend, self.account) = (backend, account) }

        func start(_ request: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void { account.start(request, emit) }

        func startScoped(_ request: LoomReadRequest, for call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
            switch request.fields {
            case .storageUsageScreen: return backend.startStorageUsage(.storageUsageScreen, call, emit)
            case .storageUsageChats: return backend.startStorageUsage(.storageUsageChats, call, emit)
            case .storageUsageMedia: return backend.startStorageUsage(.storageUsageMedia, call, emit)
            default: return account.startScoped(request, for: call, emit)
            }
        }

        func startScoped(_ request: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void { startScoped(request, for: call) { emit($0.value) } }

        func present(_ native: Any, for call: LoomCall) { account.present(native, for: call) }

        func setting(_ key: String) -> LoomAppSetting? { account.setting(key) }

        func perform(_ request: LoomActionRequest, _ call: LoomCall) {
            switch request.fields {
            case .storageUsageSetEditing, .storageUsageClearAll, .storageUsageClearSelected, .storageUsageScrollTop, .storageUsageChatToggle, .storageUsageChatOpen, .storageUsageChatClear,
                 .storageMediaSelect, .storageMediaPreview, .storageMediaStartAudio, .storageMediaShowInChat, .storageMediaClear: backend.performStorageUsageAction(request, call)
            default: account.perform(request, call)
            }
        }

        func write(_ request: LoomWriteRequest, _ call: LoomCall) { account.write(request, call) }
    }

    private static let art = "media:"
    private static let spoiler = ":spoiler"

    weak var pages: ClientPages?
    private let engine: TelegramEngine
    private let manager: AccountManager<TelegramAccountManagerTypes>?
    private let avatars: ClientAvatars
    private let appearance: ClientAppearance
    private let store = LoomStorageUsageStore()
    private let totals = LoomDataStorageState()
    private let restrictions = Atomic(value: ContentSettings.default)
    private let restricting: Disposable
    private lazy var backend = shared(hooks(nil))

    init(_ engine: TelegramEngine, manager: AccountManager<TelegramAccountManagerTypes>?, avatars: ClientAvatars, appearance: ClientAppearance) {
        (self.engine, self.manager, self.avatars, self.appearance) = (engine, manager, avatars, appearance)
        restricting = getContentSettings(postbox: engine.account.postbox).start(next: { [restrictions] in _ = restrictions.swap($0) })
    }

    deinit { restricting.dispose() }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<LoomAppDataUpdate, NoError>? {
        switch fields {
        case .dataStorage: return backend.dataStorageState()
        case .storageExceptions: return exceptions
        case .speech: return .single(LoomAppDataUpdate(["ready": true, "available": false]))
        default: return nil
        }
    }

    private var exceptions: Signal<LoomAppDataUpdate, NoError> {
        Signal<LoomAppDataUpdate, NoError> { [backend] subscriber in ActionDisposable(action: LoomReadRequest(.storageExceptions, []).map { backend.start($0, subscriber.putNext) } ?? {}) } |> deliverOnMainQueue |> map { [avatars] update in
            for peer in update.native as? [Peer] ?? [] { _ = avatars.name(peer) }
            return update
        }
    }

    func perform(_ request: LoomActionRequest) -> Bool {
        switch request.fields {
        case .refreshDataStorageUsage, .setAutoDownload, .resetAutoDownload, .setDownloadFolder, .setAutoplayGifs, .setAutoplayVideos: backend.dataStorageAction(request)
        case .storageUsageLimit, .storageUsageKeepMedia: backend.storageCacheSettingAction(request)
        case .setStorageExceptionTimeout, .addStorageExceptions, .removeStorageExceptions: backend.storageAction(request)
        case .refreshSpeech: break
        default: return false
        }
        return true
    }

    func write(_ request: LoomWriteRequest, _ call: LoomCall) -> Bool {
        guard case .setDataSensitive = request.fields else { return false }
        backend.setDataSensitive(request, call)
        return true
    }

    func backend(_ place: Place, _ account: ClientAccount) -> any LoomAppDataBackend {
        Backend(shared(hooks(place)), account)
    }

    private func shared(_ hooks: LoomAppDataAccountHooks) -> LoomAppDataAccountBackend {
        let backend = LoomAppDataAccountBackend(engine: engine, hooks: hooks)
        (backend.storageUsageStore, backend.dataStorageStore) = (store, totals)
        return backend
    }

    private func hooks(_ place: Place?) -> LoomAppDataAccountHooks {
        var hooks = LoomAppDataAccountHooks(avatars, sharing: LoomFolderSharingEngine(engine))
        hooks.accountManager = manager
        if let place {
            let host = host(place)
            hooks.storageUsageHost = { host }
        }
        return hooks
    }

    private func host(_ place: Place) -> LoomAppDataAccountHooks.StorageUsageHost {
        let own = engine.account.peerId
        return (
            scope: { [weak place] _ in place.map { ($0.key, $0.peerId, $0.opener?.key, $0.tag) } },
            appearanceHash: { [appearance] in appearance.catalog.get() |> map { $0.hashValue } |> distinctUntilChanged },
            savedAvatar: { $0 == own ? ClientAvatars.saved : "peer:\($0.toInt64())" },
            clearWidgetStorage: { _ in },
            openPeerStorage: { [weak self, weak place] id, _ in self?.pages?.openStorage(Place(peerId: id, opener: place)) },
            scrollTop: { [weak place] _ in place?.screen?.scroller?.scrollOffset.y = 0 },
            refreshed: { [weak place] _, cleared in _ = place?.screen?.send("refreshed", [.bool(cleared)]) },
            configureOuter: { _ in },
            mediaLayout: { [restrictions] message, tag in
                guard tag == "media" else { return (false, false, false) }
                let isSensitive = message.isSensitiveContent(platform: "ios", contentSettings: restrictions.with { $0 })
                return (isSensitive || message.attributes.contains { $0 is MediaSpoilerMessageAttribute }, isSensitive, ClientSharedStill(message) != nil)
            },
            syncMedia: { [weak place] _, _, items in
                for item in items where place?.messages[item.key] == nil {
                    place?.messages[item.key] = item.message
                    place?.stills[item.key] = ClientSharedStill(item.message)
                }
            },
            previewMedia: { [weak self] _, message, _ in self?.pages?.reveal(message.id) },
            startAudio: { [weak self] message, _, _ in self?.pages?.play(message) },
            showInChat: { [weak self] message in self?.pages?.reveal(message.id) }
        )
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, _ place: Place) -> Bool {
        guard let name = StorageUsageTabRoute.videoKey(from: name) ?? (name.hasPrefix(Self.art) ? String(name.dropFirst(Self.art.count)) : nil) else { return false }
        let isHidden = name.hasSuffix(Self.spoiler), key = isHidden ? String(name.dropLast(Self.spoiler.count)) : name, place = place.outer ?? place
        let pictures = avatars.pictures, still = place.stills[key], edge = Double(max(rect.width, rect.height)) * Screen.scale
        let full = isHidden ? nil : still.flatMap { pictures.image($0.resource, edge: edge * $0.stretch) }
        if let image = full ?? still?.tiny.flatMap(pictures.tiny), let whole = ClientShared.cover(rect, image.size) {
            image.draw(canvas, rect, picture: whole)
        } else if still == nil, let file = place.messages[key]?.media.first as? TelegramMediaFile, let screen = place.screen {
            badge(((file.fileName ?? "") as NSString).pathExtension, canvas, rect, screen)
        } else {
            canvas.fill(rect, Ink(0.5, 0.5, 0.5, 0.25))
        }
        return true
    }

    private func badge(_ kind: String, _ canvas: Canvas, _ rect: CGRect, _ screen: Screen) {
        canvas.fill(rect, screen.ink("accent"))
        let line = screen.type.line(String(kind.prefix(4)), screen.face(FontSpec(size: rect.width * 0.32, weight: "medium")), Ink(rgb: 0xffffff))
        canvas.text(line, x: Double(rect.minX), y: Double(rect.midY - line.size.height / 2), width: Double(rect.width), align: .center)
    }
}

private final class ClientPick {
    private var reply: ((Value) -> Void)?

    init(_ reply: @escaping (Value) -> Void) { self.reply = reply }

    deinit { reply?(.null) }

    func finish(_ value: Value) {
        reply?(value)
        reply = nil
    }
}

extension ClientPages {
    func openStorage(_ place: ClientStorage.Place) {
        guard let screen = storageScreen("storage.usage", ["peerId": .string(place.peerId.map { String($0.toInt64()) } ?? "")], place) else { return }
        screen.resized = { [weak screen] in screen?.show(["width": .double(Double($0.width)), "viewport": .double(Double($0.height + 64))]) }
        screen.embedded = { [weak self, weak place] name in
            guard let self, let place, let tab = StorageUsageTabRoute.tab(from: name) else { return nil }
            return storageTab(tab, place)
        }
        screen.scrollsFirst = { [weak screen] child, _, delta in
            guard let list = screen?.scroller else { return false }
            let left = Double(list.maxScrollOffset - list.scrollOffset.y)
            switch StorageUsageScrollHandoff.plan(paneTop: left, topInset: 0, innerOffsetY: Double(child.scroller?.scrollOffset.y ?? 0), outerOffsetY: Double(list.scrollOffset.y), scrollingDeltaY: -delta) {
            case .ignore: return false
            case let .forwardToOuter(offset):
                if let offset { list.scrollOffset.y = CGFloat(offset) }
                return true
            }
        }
        push("storage.usage", screen)
    }

    private func storageTab(_ tab: String, _ place: ClientStorage.Place) -> Screen? {
        if let known = place.tabs[tab] { return known }
        let inner = ClientStorage.Place(peerId: place.peerId, tag: tab, outer: place)
        guard let screen = storageScreen(tab == "peers" ? "storage.chats" : "storage.medialist", tab == "peers" ? [:] : ["tab": .string(tab)], inner) else { return nil }
        if tab != "peers" { screen.resized = { [weak screen] in screen?.show(["width": .double(Double($0.width))]) } }
        place.tabs[tab] = screen
        _ = screen.send("appear")
        return screen
    }

    private func storageScreen(_ id: String, _ state: [String: Value], _ place: ClientStorage.Place) -> Screen? {
        let storage = account.storage
        let screen = make(id, state, backend: storage.backend(place, account), art: { storage.draw($0, $1, $2, place) }) { [weak self] libraries in
            libraries.implementSource("media.audio") { _, _, emit in
                let disposable = ((self?.sound ?? .never()) |> deliverOnMainQueue).start(next: { emit(["id": .string($0.message.map(ClientStorage.key) ?? ""), "playing": .bool($0.isPlaying)]) })
                return { disposable.dispose() }
            }
            libraries.implementAction("media.playOrPause") { arguments, call in
                let key = arguments.first?.asString ?? ""
                if self?.resume(key) != true { call.send("audioNotQueued", [.string(key)]) }
            }
        }
        place.screen = screen
        return screen
    }

    func pickStorageExceptions(_ category: String, excluded: [String], _ call: LoomCall) {
        guard let kinds = ["privateChats": ["contacts", "bots"], "groups": ["groups"], "channels": ["channels"]][category] else { return call.reply(.null) }
        call.waiveTimeout()
        let answer = ClientPick { call.reply($0) }, ids = Set(excluded.compactMap(Int64.init).map { PeerId($0) })
        let title = labels.text(["privateChats": "StorageExceptions.Title.Private", "groups": "StorageExceptions.Title.Group"][category] ?? "StorageExceptions.Title.Channel")
        pick(ClientPicker.Request(title: title, kinds: Set(kinds), excluded: ids, isMultiple: true)) { picked, _ in answer.finish(.list(picked.map { .string($0) })) }
    }
}

extension ClientStorage {
    static func key(_ id: MessageId) -> String { "\(id.peerId.toInt64())_\(id.namespace)_\(id.id)" }
}
