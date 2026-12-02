import AlertsUI
import AppAnalytics
import Cocoa
import Foundation
import HiddenChats
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramContext
import Reactions
import TelegramCore
import TelegramTheme
import TelegramUtils

struct PeerMediaGiftsCollectionEntry: Equatable {
    let id: Int32
    let title: String
    let icon: TelegramMediaFile?
}

struct PeerMediaGiftsCollectionItem: Equatable {
    enum Kind: Equatable {
        case all
        case collection(PeerMediaGiftsCollectionEntry)
        case add
    }

    let kind: Kind

    var stableId: Int32 {
        switch kind {
        case .all:
            return -1
        case let .collection(value):
            return value.id
        case .add:
            return .max
        }
    }
}

struct PeerMediaGiftsSnapshot: Equatable {
    var access: Bool = false
    var hasAddressName: Bool = false
    var selectedCollection: Int32 = -1
    var count: Int32 = 0
    var collectionGiftsLimit: Int32 = 500
    var isEmbeddedInProfile: Bool = false
    var profileCardColor: NSColor? = nil
    var profileLabelColor: NSColor? = nil
    var hasCollections: Bool = false
    var visibleCollections: [PeerMediaGiftsCollectionItem] = []
    var allCollections: [PeerMediaGiftsCollectionEntry] = []
    var gifts: [ProfileGiftsContext.State.StarGift] = []
    var wornUniqueGiftId: Int64? = nil
    var isLoading: Bool = false
}

final class PeerMediaGiftsChipImages: LoomImageSource {
    private weak var context: (any AccountContextProtocol)?
    private let fallback: LoomImageSource?
    private var files: [Int32: TelegramMediaFile] = [:]

    static let collectionPrefix = "giftColl."
    static let addPrefix = "giftCollAdd."

    init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil) {
        self.context = context
        self.fallback = fallback
    }

    func update(collections: [PeerMediaGiftsCollectionEntry]) {
        var next: [Int32: TelegramMediaFile] = [:]
        for item in collections {
            if let icon = item.icon {
                next[item.id] = icon
            }
        }
        files = next
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("emoji:" + Self.collectionPrefix) || name.hasPrefix("emoji:" + Self.addPrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        if name.hasPrefix("emoji:" + Self.collectionPrefix) || name.hasPrefix("emoji:" + Self.addPrefix) {
            return false
        }
        return fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("emoji:" + Self.collectionPrefix) {
            guard let context, let id = Int32(name.dropFirst(("emoji:" + Self.collectionPrefix).count)), let file = files[id] else {
                update(nil, false)
                return nil
            }
            var holder: InlineStickerItemLayer?
            holder = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .framesCount(1), contentDidUpdate: { image in
                update(image, false)
            })
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        }
        if name.hasPrefix("emoji:" + Self.addPrefix) {
            guard let context, let rgba = UInt32(name.dropFirst(("emoji:" + Self.addPrefix).count), radix: 16) else {
                update(nil, false)
                return nil
            }
            let color = NSColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255, blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
            let file = LocalAnimatedSticker.menu_add.file
            var holder: InlineStickerItemLayer?
            holder = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: color), size: size, playPolicy: .framesCount(1), textColor: color, contentDidUpdate: { image in
                update(image, false)
            })
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix("emoji:" + Self.collectionPrefix) || name.hasPrefix("emoji:" + Self.addPrefix) {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }
}

enum PeerMediaGiftsLoomLibrary {
    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        let value = byte(c.redComponent) << 24 | byte(c.greenComponent) << 16 | byte(c.blueComponent) << 8 | byte(c.alphaComponent)
        return "#" + String(format: "%08x", value)
    }

    static func giftKey(_ gift: ProfileGiftsContext.State.StarGift, index: Int) -> String {
        "\(gift.gift.id)_\(gift.date)_\(index)"
    }

    private struct GiftCardInput: Equatable {
        let gift: ProfileGiftsContext.State.StarGift
        let surface: NSColor?
        let weared: Bool
    }

    static func record(_ snapshot: PeerMediaGiftsSnapshot, context: any AccountContextProtocol, cards: GiftCardsLoom, chipIcons: PeerMediaGiftsChipImages, indexGift: ((String, ProfileGiftsContext.State.StarGift) -> Void)? = nil) -> Value {
        chipIcons.update(collections: snapshot.allCollections)

        let textColor: NSColor = snapshot.profileLabelColor == nil ? theme.colors.text : .white
        let secondaryColor = snapshot.profileLabelColor ?? theme.colors.listGrayText
        let selectionFill = secondaryColor.withAlphaComponent(secondaryColor.alphaComponent * 0.15)
        let addIconHex = String(hex(textColor).dropFirst())

        let effectivePanelTint = snapshot.profileCardColor ?? theme.colors.accent
        let panelInk: String
        if let labelColor = snapshot.profileLabelColor {
            panelInk = hex(labelColor)
        } else if System.liquidGlass {
            panelInk = effectivePanelTint.lightness > 0.8 ? "#000000ff" : "#ffffffff"
        } else {
            panelInk = "text"
        }

        let visibleChips: [Value] = snapshot.visibleCollections.map { item in
            switch item.kind {
            case .all:
                return .record([
                    "id": .int(-1),
                    "kind": .string("all"),
                    "title": .string(""),
                    "emoji": .string(""),
                ])
            case let .collection(value):
                return .record([
                    "id": .int(Int(value.id)),
                    "kind": .string("collection"),
                    "title": .string(value.title),
                    "emoji": .string(value.icon != nil ? PeerMediaGiftsChipImages.collectionPrefix + "\(value.id)" : ""),
                ])
            case .add:
                return .record([
                    "id": .int(Int(Int32.max)),
                    "kind": .string("add"),
                    "title": .string(""),
                    "emoji": .string(PeerMediaGiftsChipImages.addPrefix + addIconHex),
                ])
            }
        }

        let allCollectionRecords: [Value] = snapshot.allCollections.map { value in
            .record([
                "id": .int(Int(value.id)),
                "title": .string(value.title),
            ])
        }

        var giftKeys = Set<String>()
        giftKeys.reserveCapacity(snapshot.gifts.count)
        let giftRecords: [Value] = snapshot.gifts.enumerated().map { index, gift in
            let key = giftKey(gift, index: index)
            giftKeys.insert(key)
            indexGift?(key, gift)
            let weared = gift.gift.unique.map { $0.id == snapshot.wornUniqueGiftId } ?? false
            return cards.record(key: key, input: GiftCardInput(gift: gift, surface: snapshot.profileCardColor, weared: weared)) {
                let option = GiftOptionsRowItem.Option.initialize(gift, context: context, profileGrid: true)
                let base = cards.record(option, key: key, catalog: false, surface: snapshot.profileCardColor)
                guard case let .record(fields) = base else { return base }
                return .record(fields.merging([
                    "hasReference": .bool(gift.reference != nil),
                    "isUnique": .bool(gift.gift.unique != nil),
                    "pinnedToTop": .bool(gift.pinnedToTop),
                    "savedToProfile": .bool(gift.savedToProfile),
                    "weared": .bool(weared),
                    "collectionIds": .list((gift.collectionIds ?? []).map { .int(Int($0)) }),
                ]))
            }
        }
        cards.keep(giftKeys)

        return .record([
            "ready": .bool(true),
            "loading": .bool(snapshot.isLoading),
            "access": .bool(snapshot.access),
            "hasAddressName": .bool(snapshot.hasAddressName),
            "selectedCollection": .int(Int(snapshot.selectedCollection)),
            "count": .int(Int(snapshot.count)),
            "collectionGiftsLimit": .int(Int(snapshot.collectionGiftsLimit)),
            "liquidGlass": .bool(System.liquidGlass),
            "inProfile": .bool(snapshot.isEmbeddedInProfile),
            "transparent": .bool(snapshot.isEmbeddedInProfile || snapshot.profileCardColor != nil),
            "chipTextColor": .string(snapshot.profileLabelColor == nil ? "text" : "#ffffffff"),
            "chipSelectionFill": .string(snapshot.profileLabelColor == nil ? "listGray@0.15" : hex(selectionFill)),
            "emptyTitleColor": .string(snapshot.profileLabelColor == nil ? "text" : "#ffffffff"),
            "emptyTextColor": .string(snapshot.profileLabelColor == nil ? "secondary" : hex(snapshot.profileLabelColor!)),
            "panelTint": .string(snapshot.profileCardColor.map(hex) ?? "accent"),
            "panelInk": .string(panelInk),
            "hasCollections": .bool(snapshot.hasCollections),
            "collections": .list(visibleChips),
            "allCollections": .list(allCollectionRecords),
            "gifts": .list(giftRecords),
        ])
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, starGiftsProfile: ProfileGiftsContext?, isEmbeddedInProfile: Bool) -> (libraries: LoomLibraries, layers: LoomHostedLayerFactory, images: LoomImageSource, external: PeerMediaGiftsExternalArguments, hostTextRegistry: LoomHostText) {
        let session = Session(context: context, peerId: peerId, starGiftsProfile: starGiftsProfile, isEmbeddedInProfile: isEmbeddedInProfile)
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaGifts])

        libraries.implementSource("peerMediaGifts.state") { _, _, update in
            session.start(update: update)
            return {
                session.stop()
            }
        }
        libraries.implementAction("peerMediaGifts.selectCollection") { args, _ in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            session.selectCollection(id)
        }
        libraries.implementAction("peerMediaGifts.createCollection") { args, call in
            let giftKey = args.first?.asString
            session.createCollection(giftKey: giftKey, window: session.window(for: call))
        }
        libraries.implementAction("peerMediaGifts.renameCollection") { args, call in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            session.renameCollection(id: id, window: session.window(for: call))
        }
        libraries.implementAction("peerMediaGifts.deleteCollection") { args, _ in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            session.deleteCollection(id: id)
        }
        libraries.implementAction("peerMediaGifts.shareCollection") { args, call in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            session.shareCollection(id: id, window: session.window(for: call))
        }
        libraries.implementAction("peerMediaGifts.openAddGifts") { args, _ in
            guard let id = args.first?.asInt.flatMap(Int32.init(exactly:)) else { return }
            session.openAddGifts(collectionId: id)
        }
        libraries.implementAction("peerMediaGifts.toggleGiftInCollection") { args, _ in
            guard args.count == 2, let id = args[0].asInt.flatMap(Int32.init(exactly:)), let key = args[1].asString else { return }
            session.toggleGiftInCollection(collectionId: id, giftKey: key)
        }
        libraries.implementAction("peerMediaGifts.openGift") { args, call in
            guard let key = args.first?.asString else { return }
            session.openGift(giftKey: key, call: call)
        }
        libraries.implementAction("peerMediaGifts.togglePin") { args, _ in
            guard let key = args.first?.asString else { return }
            session.togglePin(giftKey: key)
        }
        libraries.implementAction("peerMediaGifts.toggleWear") { args, _ in
            guard let key = args.first?.asString else { return }
            session.toggleWear(giftKey: key)
        }
        libraries.implementAction("peerMediaGifts.transferGift") { args, call in
            guard let key = args.first?.asString else { return }
            session.transferGift(giftKey: key, call: call)
        }
        libraries.implementAction("peerMediaGifts.toggleVisibility") { args, _ in
            guard let key = args.first?.asString else { return }
            session.toggleVisibility(giftKey: key)
        }
        libraries.implementAction("peerMediaGifts.copyGiftLink") { args, _ in
            guard let key = args.first?.asString else { return }
            session.copyGiftLink(giftKey: key)
        }
        libraries.implementAction("peerMediaGifts.loadMore") { _, _ in
            session.loadMore()
        }
        libraries.implementAction("peerMediaGifts.reorderCollections") { args, _ in
            guard let ids = args.first?.asList?.compactMap({ $0.asInt.flatMap(Int32.init(exactly:)) }) else { return }
            session.reorderCollections(order: ids)
        }

        let external = PeerMediaGiftsExternalArguments(
            setAlbum: { [weak session] album in
                session?.selectCollection(album)
            },
            setProfileColors: { [weak session] cardColor, labelColor in
                session?.setProfileColors(cardColor: cardColor, labelColor: labelColor)
            },
            menuItems: { [weak session] in
                session?.menuItems() ?? []
            }
        )

        return (libraries, session.giftCards.layers, session.giftCards.images, external, session.giftCards.hostTextRegistry)
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let starGiftsProfile: ProfileGiftsContext?
        let isEmbeddedInProfile: Bool
        let giftsContext: ProfileGiftsContext
        let collectionsContext: ProfileGiftsCollectionsContext
        let chipImages: PeerMediaGiftsChipImages
        let giftCards: GiftCardsLoom

        private let actionsDisposable = DisposableSet()
        private let collectionsDisposable = DisposableDict<Int32>()
        private let sourceDisposable = MetaDisposable()
        private var collectionsContexts: [Int32: ProfileGiftsContext] = [:]
        private var currentGiftsByKey: [String: ProfileGiftsContext.State.StarGift] = [:]
        private var onUpdate: ((Value) -> Void)?
        private weak var presentedGiftModal: ModalViewController?

        private struct LiveState {
            var peer: EnginePeer?
            var starsState: StarsContext.State?
            var collectionsState: [Int32: ProfileGiftsContext.State] = [:]
            var collections: [PeerMediaGiftsCollectionItem] = []
            var selectedCollection: Int32 = -1
            var profileCardColor: NSColor?
            var profileLabelColor: NSColor?
            var hasInitialData = false

            var allState: ProfileGiftsContext.State? {
                collectionsState[-1]
            }

            var effectiveState: ProfileGiftsContext.State? {
                collectionsState[selectedCollection] ?? allState
            }

            var gifts: [ProfileGiftsContext.State.StarGift] {
                let item = collections.first(where: { $0.stableId == selectedCollection }) ?? .init(kind: .all)
                switch item.kind {
                case .all:
                    return collectionsState[-1]?.filteredGifts ?? []
                case let .collection(value):
                    return collectionsState[value.id]?.filteredGifts ?? []
                case .add:
                    return []
                }
            }

            func contains(collectionId: Int32, gift: ProfileGiftsContext.State.StarGift) -> Bool {
                gift.collectionIds?.contains(collectionId) == true
            }
        }

        private var state = LiveState()
        private let collectionsLimit: Int32
        private let collectionGiftsLimit: Int32

        init(context: any AccountContextProtocol, peerId: PeerId, starGiftsProfile: ProfileGiftsContext?, isEmbeddedInProfile: Bool) {
            self.context = context
            self.peerId = peerId
            self.starGiftsProfile = starGiftsProfile
            self.isEmbeddedInProfile = isEmbeddedInProfile
            let giftsContext = starGiftsProfile ?? ProfileGiftsContext(account: context.account, peerId: peerId)
            self.giftsContext = giftsContext
            self.collectionsContext = ProfileGiftsCollectionsContext(account: context.account, peerId: peerId, allGiftsContext: giftsContext)
            self.collectionsLimit = context.appConfiguration.getGeneralValue("stargifts_collections_limit", orElse: 10)
            self.collectionGiftsLimit = context.appConfiguration.getGeneralValue("stargifts_collection_gifts_limit", orElse: 500)
            let fallbackImages = (context as? LoomUIContextProviding)?.loomImages
            let chipImages = PeerMediaGiftsChipImages(context: context, fallback: fallbackImages)
            self.chipImages = chipImages
            self.giftCards = GiftCardsLoom(context: context, fallback: chipImages)
            self.actionsDisposable.add(collectionsDisposable)
        }

        deinit {
            stop()
            actionsDisposable.dispose()
            collectionsContexts = [:]
        }

        func window(for call: LoomCall) -> Window {
            let controller = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            return (call.origin as? NSView)?.window as? Window ?? bestWindow(context, controller)
        }

        private func activeGiftsContext() -> ProfileGiftsContext? {
            if state.selectedCollection == -1 {
                return giftsContext
            }
            if state.collections.contains(where: { $0.stableId == state.selectedCollection }) {
                return collectionsContext.giftsContextForCollection(id: state.selectedCollection)
            }
            return giftsContext
        }

        private func hasAccess() -> Bool {
            state.peer?.id == context.peerId || state.peer?._asPeer().groupAccess.isCreator == true
        }

        private func publish() {
            guard state.hasInitialData, let onUpdate else { return }
            let access = hasAccess()
            let visibleCollections = state.collections.filter { item in
                if let colState = state.collectionsState[item.stableId] {
                    return access || !colState.gifts.isEmpty
                } else {
                    return item.kind == .add
                }
            }
            let allCollections: [PeerMediaGiftsCollectionEntry] = state.collections.compactMap { item in
                if case let .collection(value) = item.kind { return value }
                return nil
            }
            let gifts = state.gifts
            currentGiftsByKey.removeAll(keepingCapacity: true)
            currentGiftsByKey.reserveCapacity(gifts.count)

            let wornId: Int64?
            if case let .starGift(id, _, _, _, _, _, _, _, _)? = state.peer?.emojiStatus?.content {
                wornId = id
            } else {
                wornId = nil
            }

            let isLoading: Bool
            if case .loading? = state.effectiveState?.dataState, gifts.isEmpty {
                isLoading = true
            } else {
                isLoading = false
            }

            let snapshot = PeerMediaGiftsSnapshot(
                access: access,
                hasAddressName: state.peer?.addressName != nil,
                selectedCollection: state.selectedCollection,
                count: state.allState?.count ?? 0,
                collectionGiftsLimit: collectionGiftsLimit,
                isEmbeddedInProfile: isEmbeddedInProfile,
                profileCardColor: state.profileCardColor,
                profileLabelColor: state.profileLabelColor,
                hasCollections: !state.collections.isEmpty,
                visibleCollections: visibleCollections,
                allCollections: allCollections,
                gifts: gifts,
                wornUniqueGiftId: wornId,
                isLoading: isLoading
            )
            onUpdate(PeerMediaGiftsLoomLibrary.record(snapshot, context: context, cards: giftCards, chipIcons: chipImages, indexGift: { key, gift in
                self.currentGiftsByKey[key] = gift
            }))
        }

        func start(update: @escaping (Value) -> Void) {
            onUpdate = update
            let peerSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            sourceDisposable.set(combineLatest(queue: .mainQueue(), giftsContext.state, peerSignal, context.starsContext.state, collectionsContext.state, appearanceSignal).startStrict(next: { [weak self] gifts, peer, starsState, collectionsState, _ in
                guard let self else { return }
                self.state.hasInitialData = true
                self.state.collectionsState[-1] = gifts
                self.state.peer = peer
                self.state.starsState = starsState

                if collectionsState.collections.isEmpty {
                    self.state.collections = []
                } else {
                    var list: [PeerMediaGiftsCollectionItem] = [.init(kind: .all)] + collectionsState.collections.map {
                        .init(kind: .collection(.init(id: $0.id, title: $0.title, icon: $0.icon)))
                    }
                    let access = peer?.id == self.context.peerId || peer?._asPeer().groupAccess.isCreator == true
                    if access, self.collectionsLimit > collectionsState.collections.count {
                        list.append(.init(kind: .add))
                    }
                    self.state.collections = list
                }

                if !self.state.collections.contains(where: { $0.stableId == self.state.selectedCollection }) {
                    self.state.selectedCollection = -1
                }

                var validKeys: Set<Int32> = []
                for collection in collectionsState.collections {
                    if self.collectionsContexts[collection.id] == nil {
                        let colCtx = self.collectionsContext.giftsContextForCollection(id: collection.id)
                        self.collectionsContexts[collection.id] = colCtx
                        self.collectionsDisposable.set((colCtx.state |> deliverOnMainQueue).start(next: { [weak self] colState in
                            guard let self else { return }
                            self.state.collectionsState[collection.id] = colState
                            self.publish()
                        }), forKey: collection.id)
                    }
                    validKeys.insert(collection.id)
                }

                for key in Array(self.collectionsContexts.keys) where !validKeys.contains(key) {
                    self.collectionsContexts.removeValue(forKey: key)
                    self.collectionsDisposable.set(nil, forKey: key)
                    self.state.collectionsState.removeValue(forKey: key)
                }

                self.publish()
            }))
        }

        func stop() {
            onUpdate = nil
            sourceDisposable.set(nil)
            for key in Array(collectionsContexts.keys) {
                collectionsDisposable.set(nil, forKey: key)
            }
            collectionsContexts = [:]
        }

        func selectCollection(_ id: Int32) {
            state.selectedCollection = id
            publish()
        }

        func setProfileColors(cardColor: NSColor?, labelColor: NSColor?) {
            state.profileCardColor = cardColor
            state.profileLabelColor = labelColor
            publish()
        }

        func createCollection(giftKey: String?, window: Window) {
            let gift = giftKey.flatMap { currentGiftsByKey[$0] }
            var text = ""
            var data = ModalAlertData(
                title: L.peerMedia.giftsCollectionNewTitle,
                info: L.peerMedia.giftsCollectionNewInfo,
                description: nil,
                ok: L.peerMedia.giftsCollectionNewOk,
                options: [],
                mode: .confirm(text: L.modal.cancel, isThird: false)
            )
            data.footerField = .init(id: "collectionTitle", context: context, placeholder: L.peerMedia.giftsCollectionNewPlaceholder, limit: 16, text: text) { value, _ in
                text = value
            }
            showModalAlert(for: window, data: data, completion: { [weak self] _ in
                guard let self else { return }
                self.actionsDisposable.add((self.collectionsContext.createCollection(title: text, starGifts: gift.map { [$0] } ?? []) |> deliverOnMainQueue).start(next: { [weak self] created in
                    guard let self, let id = created?.id else { return }
                    self.state.selectedCollection = id
                    self.publish()
                }))
            })
        }

        func renameCollection(id: Int32, window: Window) {
            guard let entry = state.collections.compactMap({ item -> PeerMediaGiftsCollectionEntry? in
                if case let .collection(value) = item.kind, value.id == id { return value }
                return nil
            }).first else { return }

            var text = entry.title
            var data = ModalAlertData(
                title: L.peerMedia.giftsCollectionUpdateTitle,
                info: L.peerMedia.giftsCollectionUpdateInfo,
                description: nil,
                ok: L.peerMedia.giftsCollectionUpdateOk,
                options: [],
                mode: .confirm(text: L.modal.cancel, isThird: false)
            )
            data.footerField = .init(id: "collectionTitle", context: context, placeholder: L.peerMedia.giftsCollectionUpdatePlaceholder, limit: 16, text: text) { value, _ in
                text = value
            }
            showModalAlert(for: window, data: data, completion: { [weak self] _ in
                guard let self else { return }
                self.actionsDisposable.add(self.collectionsContext.renameCollection(id: id, title: text).start())
            })
        }

        func deleteCollection(id: Int32) {
            actionsDisposable.add(collectionsContext.deleteCollection(id: id).start())
        }

        func shareCollection(id: Int32, window: Window) {
            guard let address = state.peer?._asPeer().addressName else { return }
            AppActions.perform(.starsShareLink, context, (context.meUrlPrefix + "\(address)/c/\(id)", window))
        }

        func openAddGifts(collectionId: Int32) {
            if let modal = SelectGiftsModalController(context: context, collectionId: collectionId, peerId: peerId, callback: { [weak self] selected, unselected in
                guard let self else { return }
                var actions: [ProfileGiftsCollectionsContext.UpdateAction] = []
                if !selected.isEmpty {
                    actions.append(.addGifts(selected))
                }
                if !unselected.isEmpty {
                    actions.append(.removeGifts(unselected.compactMap(\.reference)))
                }
                self.actionsDisposable.add(self.collectionsContext.updateCollection(id: collectionId, actions: actions).startStrict(next: { [weak self] _ in
                    self?.starGiftsProfile?.reload()
                }))
            }) {
                showModal(with: modal, for: context.window)
            }
        }

        func toggleGiftInCollection(collectionId: Int32, giftKey: String) {
            guard let gift = currentGiftsByKey[giftKey], let reference = gift.reference else { return }
            if state.contains(collectionId: collectionId, gift: gift) {
                actionsDisposable.add(collectionsContext.removeGifts(id: collectionId, gifts: [reference]).start())
            } else {
                actionsDisposable.add(collectionsContext.addGifts(id: collectionId, gifts: [gift]).start())
            }
        }

        private var hasPresentedGiftModal: Bool {
            presentedGiftModal?.modal != nil
        }

        private func presentGiftModal(_ controller: ModalViewController, morphSource: @escaping () -> NSView?) {
            presentedGiftModal = controller
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }

        func openGift(giftKey: String, call: LoomCall) {
            guard !hasPresentedGiftModal, let option = currentGiftsByKey[giftKey], let toPeer = state.peer else { return }
            let hiddenChats = HiddenChatsContext.context(for: context.account).current
            let fromPeer = option.fromPeer.flatMap { hiddenChats.allowsActivity(from: $0.id) ? $0 : nil }
            let view = call.origin as? LoomView
            let elementId = "gift." + giftKey
            let morphSource: () -> NSView? = { [weak view] in
                view?.interactionView(id: elementId)
            }

            let transaction = StarsContext.State.Transaction(
                flags: [],
                id: "",
                count: .init(amount: .init(value: option.gift.generic?.price ?? 0, nanos: 0), currency: .stars),
                date: option.date,
                peer: .peer(toPeer),
                title: "",
                description: nil,
                photo: nil,
                transactionDate: nil,
                transactionUrl: nil,
                paidMessageId: nil,
                giveawayMessageId: nil,
                media: [],
                subscriptionPeriod: nil,
                starGift: option.gift,
                floodskipNumber: nil,
                starrefCommissionPermille: nil,
                starrefPeerId: nil,
                starrefAmount: nil,
                paidMessageCount: nil,
                premiumGiftMonths: nil,
                adsProceedsFromDate: nil,
                adsProceedsToDate: nil
            )

            let purpose: Star_TransactionPurpose = .starGift(
                gift: option.gift,
                convertStars: option.convertStars ?? 0,
                text: option.text,
                entities: option.entities,
                nameHidden: option.fromPeer != nil,
                savedToProfile: option.savedToProfile,
                converted: option.convertStars == nil,
                fromProfile: true,
                upgraded: false,
                prepaidUpgradeHash: option.prepaidUpgradeHash,
                transferStars: option.convertStars,
                canExportDate: option.canExportDate,
                reference: option.reference,
                sender: nil,
                saverId: nil,
                canTransferDate: nil,
                canResaleDate: nil,
                dropOriginalDetailsStars: option.dropOriginalDetailsStars,
                canUpgrade: option.canUpgrade,
                number: option.number,
                isRefunded: option.isRefunded,
                canCraftAt: option.canCraftAt,
                craftChancePermille: option.gift.unique?.craftChancePermille,
                upgradeStars: option.upgradeStars
            )

            switch option.gift {
            case let .unique(gift):
                if let controller = StarGift_Nft_Controller(
                    context: context,
                    gift: option.gift,
                    source: .quickLook(toPeer, gift),
                    transaction: transaction,
                    purpose: .starGift(
                        gift: option.gift,
                        convertStars: option.convertStars,
                        text: option.text,
                        entities: option.entities,
                        nameHidden: option.nameHidden,
                        savedToProfile: option.savedToProfile,
                        converted: false,
                        fromProfile: true,
                        upgraded: false,
                        prepaidUpgradeHash: option.prepaidUpgradeHash,
                        transferStars: option.transferStars,
                        canExportDate: option.canExportDate,
                        reference: option.reference,
                        sender: fromPeer,
                        saverId: nil,
                        canTransferDate: option.canTransferDate,
                        canResaleDate: option.canResaleDate,
                        dropOriginalDetailsStars: option.dropOriginalDetailsStars,
                        canUpgrade: option.canUpgrade,
                        number: option.number,
                        isRefunded: false,
                        canCraftAt: option.canCraftAt,
                        craftChancePermille: option.gift.unique?.craftChancePermille,
                        upgradeStars: option.upgradeStars
                    ),
                    giftsContext: activeGiftsContext(),
                    pinnedInfo: option.reference.flatMap { .init(pinnedInfo: option.pinnedToTop, reference: $0) }
                ) {
                    presentGiftModal(controller, morphSource: morphSource)
                }
            default:
                if let modal = Star_TransactionScreen(
                    context: context,
                    fromPeerId: peerId,
                    peer: fromPeer,
                    transaction: transaction,
                    purpose: purpose,
                    reference: option.reference,
                    profileContext: activeGiftsContext()
                ) {
                    presentGiftModal(modal, morphSource: morphSource)
                }
            }
        }

        func togglePin(giftKey: String) {
            guard let option = currentGiftsByKey[giftKey], let reference = option.reference else { return }
            var pinned = state.allState?.gifts.filter { $0.pinnedToTop } ?? []
            if !option.pinnedToTop {
                pinned.insert(option, at: 0)
                pinned = Array(pinned.prefix(6))
            } else {
                pinned.removeAll(where: { $0.reference == reference })
            }
            activeGiftsContext()?.updatePinnedToTopStarGifts(references: pinned.compactMap(\.reference))
        }

        func toggleWear(giftKey: String) {
            guard let option = currentGiftsByKey[giftKey], let peer = state.peer?._asPeer(), let unique = option.gift.unique, let file = unique.file else { return }
            context.reactions.setStatus(file, peer: peer, timestamp: context.timestamp, timeout: nil, fromRect: nil, starGift: unique)
        }

        func transferGift(giftKey: String, call: LoomCall) {
            guard let option = currentGiftsByKey[giftKey], let reference = option.reference, let unique = option.gift.unique else { return }
            let controller = (call.origin as? NSView).flatMap { LoomScreenController.owner(of: $0) }
            let window = window(for: call)
            let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: controller?.analyticsContext ?? Analytics.shared.unresolvedContext())
            let presentation = analyticsContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            let canExportDate = option.canExportDate
            let transferStars = option.transferStars
            let starsState = state.starsState
            let targetContext = activeGiftsContext() ?? giftsContext

            if let transferController = giftTransferController(
                context: context,
                window: window,
                analyticsContext: analyticsContext,
                gift: unique,
                reference: reference,
                giftsContext: targetContext,
                canExportDate: canExportDate,
                transferStars: transferStars,
                transfer: { [weak self] peer, dismiss in
                    guard let self else { return }
                    let transferContext = analyticsContext.restricting(peerId: peer.id)
                    let transferPresentation = transferContext.beginPresentation()
                    defer { withExtendedLifetime(transferPresentation) {} }
                    if let transferStars, let starsState, starsState.balance.value < transferStars {
                        AppActions.perform(.featureShowStarsPurchase, self.context, (window, .stars, nil, transferStars, transferContext))
                        return
                    }
                    dismiss()
                    if let giftsContext = self.activeGiftsContext() {
                        _ = transferContext.preservingPresentation(starGiftTransferOutcome(giftsContext.transferStarGift(prepaid: transferStars == nil, reference: reference, peerId: peer.id))).startStandalone(next: { outcome in
                            switch outcome {
                            case .transferred:
                                _ = transferContext.preservingPresentation(showModalSuccess(for: self.context.window, icon: theme.icons.successModalProgress, delay: 1.5)).start()
                            case let .failed(error):
                                presentStarGiftTransferFailure(error, window: self.context.window)
                            }
                        })
                    }
                }
            ) {
                showModal(with: transferController, for: window)
            }
        }

        func toggleVisibility(giftKey: String) {
            guard let option = currentGiftsByKey[giftKey], let reference = option.reference else { return }
            activeGiftsContext()?.updateStarGiftAddedToProfile(reference: reference, added: !option.savedToProfile)
        }

        func copyGiftLink(giftKey: String) {
            guard let unique = currentGiftsByKey[giftKey]?.gift.unique else { return }
            copyToClipboard(unique.link(context))
        }

        func loadMore() {
            if state.selectedCollection == -1 {
                giftsContext.loadMore()
            } else {
                collectionsContext.giftsContextForCollection(id: state.selectedCollection).loadMore()
            }
        }

        func reorderCollections(order: [Int32]) {
            _ = collectionsContext.reorderCollections(order: order).start()
        }

        func menuItems() -> [ContextMenuItem] {
            var items: [ContextMenuItem] = []

            if let peer = state.peer?._asPeer(), peer.id == context.peerId || peer.groupAccess.isCreator {
                items.append(ContextMenuItem(L.peerMedia.giftsCollectionContextAddCollection, handler: { [weak self] in
                    guard let self else { return }
                    self.createCollection(giftKey: nil, window: bestWindow(self.context, nil))
                }, itemImage: MenuAnimation.menu_add.value))
                items.append(ContextSeparatorItem())
            }

            if let peer = state.peer?._asPeer(), peer.isChannel, let notificationsEnabled = state.allState?.notificationsEnabled {
                items.append(ContextMenuItem(L.peerInfo.giftsChannelNotify, handler: { [weak self] in
                    guard let self else { return }
                    _ = self.context.engine.payments.toggleStarGiftsNotifications(peerId: peer.id, enabled: !notificationsEnabled).start()
                    self.state.collectionsState[-1]?.notificationsEnabled = !notificationsEnabled
                    self.publish()
                    showModalText(for: self.context.window, text: !notificationsEnabled ? L.peerInfo.giftsChannelNotifyTooltip : L.peerInfo.giftsChannelNotifyDisabledTooltip)
                }, state: notificationsEnabled ? .on : nil))
                items.append(ContextSeparatorItem())
            }

            if let peer = state.peer?._asPeer(), let giftState = state.effectiveState {
                let allFilters: [ProfileGiftsContext.Filters] = [.unlimited, .limitedUpgradable, .limitedNonUpgradable, .unique]

                let switchToFilter: (ProfileGiftsContext.Filters) -> Void = { [weak self] value in
                    var updatedFilter = giftState.filter
                    updatedFilter.remove(.unlimited)
                    updatedFilter.remove(.limitedUpgradable)
                    updatedFilter.remove(.limitedNonUpgradable)
                    updatedFilter.remove(.unique)
                    updatedFilter.insert(value)
                    self?.activeGiftsContext()?.updateFilter(updatedFilter)
                }

                let toggleFilter: (ProfileGiftsContext.Filters) -> Void = { [weak self] value in
                    var updatedFilter = giftState.filter
                    let allEnabled = allFilters.allSatisfy { updatedFilter.contains($0) }
                    if allEnabled && value != .hidden && value != .displayed {
                        switchToFilter(value)
                    } else {
                        if updatedFilter.contains(value) {
                            updatedFilter.remove(value)
                        } else {
                            updatedFilter.insert(value)
                        }
                        if !updatedFilter.contains(.unlimited) && !updatedFilter.contains(.limitedUpgradable) && !updatedFilter.contains(.limitedNonUpgradable) && !updatedFilter.contains(.unique) {
                            updatedFilter.insert(.unlimited)
                        }
                        if !updatedFilter.contains(.displayed) && !updatedFilter.contains(.hidden) {
                            if value == .displayed {
                                updatedFilter.insert(.hidden)
                            } else {
                                updatedFilter.insert(.displayed)
                            }
                        }
                        self?.activeGiftsContext()?.updateFilter(updatedFilter)
                    }
                }

                if state.selectedCollection == -1 {
                    items.append(ContextMenuItem(giftState.sorting == .value ? L.peerInfo.giftsSortByDate : L.peerInfo.giftsSortByValue, handler: { [weak self] in
                        self?.activeGiftsContext()?.updateSorting(giftState.sorting == .value ? .date : .value)
                    }))
                    items.append(ContextSeparatorItem())
                }

                items.append(ContextMenuItem(L.peerInfo.giftsUnlimited, handler: {
                    toggleFilter(.unlimited)
                }, state: giftState.filter.contains(.unlimited) ? .on : nil))

                items.append(ContextMenuItem(L.peerInfo.giftsLimited, handler: {
                    toggleFilter(.limitedNonUpgradable)
                }, state: giftState.filter.contains(.limitedNonUpgradable) ? .on : nil))

                items.append(ContextMenuItem(L.selectGifts.filterUpgradable, handler: {
                    toggleFilter(.limitedUpgradable)
                }, state: giftState.filter.contains(.limitedUpgradable) ? .on : nil))

                items.append(ContextMenuItem(L.peerInfo.giftsUnique, handler: {
                    toggleFilter(.unique)
                }, state: giftState.filter.contains(.unique) ? .on : nil))

                if peer.groupAccess.canManageGifts || peer.id == context.peerId {
                    items.append(ContextSeparatorItem())
                    items.append(ContextMenuItem(L.peerInfo.giftsDisplayed, handler: {
                        toggleFilter(.displayed)
                    }, state: giftState.filter.contains(.displayed) ? .on : nil))
                    items.append(ContextMenuItem(L.peerInfo.giftsHidden, handler: {
                        toggleFilter(.hidden)
                    }, state: giftState.filter.contains(.hidden) ? .on : nil))
                }
            }

            return items
        }
    }
}
