import InputDataUI
import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private extension CGRect {
    init(_ value: Value?) {
        guard case let .record(fields)? = value else { self = .zero; return }
        let side = { (key: String) in CGFloat(fields[key]?.asFiniteDouble ?? 0) }
        self.init(x: side("x"), y: side("y"), width: side("w"), height: side("h"))
    }

    var loomValue: Value {
        .record(["x": .double(minX), "y": .double(minY), "w": .double(width), "h": .double(height)])
    }
}

final class ProfileGiftOrbitPlanes {
    let sprites = LoomLayerHostSlot(plane: .content, name: "back")
    let back = LoomLayerHostSlot(plane: .pointer, name: "back")
    let front = LoomLayerHostSlot(plane: .foreground, name: "front")
    let rim = LoomLayerHostSlot(plane: .content, name: "rim")
    var onAvatarRim: ((Value) -> Void)?
    var onAttach: ((Bool) -> Void)?

    weak var driver: ProfileGiftOrbitDriver? {
        didSet {
            for slot in [sprites, back, front] {
                slot.probe = slot === sprites ? nil : "takes"
                slot.onChange = { [weak driver] in driver?.setNeedsRefresh() }
                slot.host = driver?.host
            }
            if driver !== oldValue { showRim(nil, .null) }
            if (driver == nil) != (oldValue == nil) { onAttach?(driver != nil) }
        }
    }

    func showRim(_ host: LoomLayerHost?, _ light: Value) {
        rim.host = host
        guard case let .record(fields) = light else { onAvatarRim?(.null); return }
        onAvatarRim?(.record(["scale": .double(1), "rim": .list(["x", "y", "w", "h"].map { fields[$0] ?? .null }), "beats": fields["beats"] ?? .null]))
    }

    func layer(_ element: any LoomMediaSlot) -> LoomHostedLayer? {
        switch element.image {
        case "peerHeader:giftOrbit:front": return front
        case "peerHeader:giftOrbit:back": return back
        case "peerHeader:giftOrbit:sprites": return sprites
        case "peerHeader:giftOrbit:rim": return rim
        default: return nil
        }
    }

    func handle(_ name: String, _ args: [Value]) {
        guard name == "giftOrbit", args.count == 4, let x = args[2].asFiniteDouble, let y = args[3].asFiniteDouble else { return }
        (args[0].asString == "front" ? front : back).deliver("pointer", at: CGPoint(x: x, y: y), [args[1]])
    }
}

struct ProfileGiftMorph {
    let frame: () -> CGRect?
    let hold: (Bool) -> Void
    let landing: () -> LoomHostLayer?
}

final class ProfileGiftOrbitDriver {
    static let source = LoomScreenSource.bundled(id: "peer.info.gift.orbit", bundle: .module)

    private struct Picture {
        let model: EmojiFrameRegistration
        let pattern: EmojiFrameRegistration?
        var symbol: LoomPixelImage?
        var request: EmojiFirstFrameRequest?
    }

    private weak var planes: ProfileGiftOrbitPlanes?
    private(set) lazy var avatarRim = (try? LoomScreenSource.bundled(id: "peer.info.gift.rim", bundle: .module).bundledDocument()).map {
        LoomLayerHost(document: $0, trust: .app, startsSources: false)
    }
    private(set) lazy var host: LoomLayerHost? = (try? Self.source.bundledDocument()).map { document in
        let host = LoomLayerHost(document: document, trust: .app, startsSources: false)
        _ = host.foreground
        host.playsMedia = true
        host.theme.images = { [weak self] name in
            name.hasPrefix("giftSymbol:") ? self?.pictures[String(name.dropFirst(11))]?.symbol : nil
        }
        host.onEmit = { [weak self] name, _ in
            switch name {
            case "light": DispatchQueue.main.async { self?.lightAvatar() }
            case "glow": self?.lightClub()
            case "song": self?.playSong()
            case "open": self?.present()
            default: break
            }
        }
        return host
    }
    private var gifts: [String: ProfileGiftsContext.State.StarGift] = [:], order: [String] = []
    private var pictures: [String: Picture] = [:]
    private var status: Int64?
    private var transitionFraction: CGFloat = 1
    private var page = Value.null
    private var scheduledAnimateIn = false, refreshScheduled = false
    private let giftsDisposable = MetaDisposable(), musicDisposable = MetaDisposable()
    private let music = ProfileGiftMusic()
    private var musicPeerId: EnginePeer.Id?
    private var giftsContext: ProfileGiftsContext?
    private var context: (any AccountContextProtocol)?
    private var peer: EnginePeer?
    private let isPlain = LoomSkinHost.token("profileGiftGlass", screen: "peerinfo.root") == 0

    var avatarFrame: CGRect = .zero {
        didSet { if avatarFrame != oldValue { setNeedsRefresh() } }
    }
    var blockFrame: CGRect = .zero {
        didSet { if blockFrame != oldValue, let attached { attached.sprites.hostFrame = blockFrame.isEmpty ? nil : blockFrame; setNeedsRefresh() } }
    }
    var hasColoredProfile = false
    var musicLighting: ((Double, LoomRecord) -> Void)?
    var openGift: ((any AccountContextProtocol, EnginePeer, ProfileGiftsContext.State.StarGift, ProfileGiftsContext?, ProfileGiftMorph) -> Void)?

    deinit {
        giftsDisposable.dispose()
        musicDisposable.dispose()
        pictures.values.forEach { $0.request?.cancel() }
        if let planes, planes.driver == nil { planes.showRim(nil, .null) }
    }

    private var attached: ProfileGiftOrbitPlanes? { planes?.driver === self ? planes : nil }

    func updateViewport(_ planes: ProfileGiftOrbitPlanes?) {
        guard self.planes !== planes || planes?.driver !== self else { return }
        if let current = self.planes, current.driver === self { current.driver = nil }
        self.planes = planes
        planes?.driver = self
        planes?.sprites.hostFrame = blockFrame.isEmpty ? nil : blockFrame
        refresh()
    }

    func update(context: any AccountContextProtocol, giftsContext: ProfileGiftsContext, peer: EnginePeer, avatarTransitionFraction: CGFloat, scroll: Value) {
        self.context = context
        if self.giftsContext !== giftsContext || self.peer?.id != peer.id {
            self.giftsContext = giftsContext
            self.peer = peer
            let worn = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id)) |> map { peer -> Int64? in
                if case let .starGift(id, _, _, _, _, _, _, _, _) = peer?._asPeer().emojiStatus?.content { return id }
                return nil
            } |> distinctUntilChanged
            giftsDisposable.set(combineLatest(queue: .mainQueue(), giftsContext.state, worn).start(next: { [weak self] state, worn in
                self?.show(state.gifts, worn: worn)
            }))
        }
        let phase = { (fraction: CGFloat) in (fraction > 0, fraction >= 0.05, fraction < 1) }
        let changed = phase(transitionFraction) != phase(avatarTransitionFraction) || scroll != page
        (transitionFraction, page) = (avatarTransitionFraction, scroll)
        if changed { refresh() } else if host?.value(of: "club") ?? .null != .null { lightClub() }
    }

    func resetGifts() {
        guard giftsContext != nil else { return }
        transitionFraction = 1
        giftsDisposable.set(nil)
        (giftsContext, context, peer) = (nil, nil, nil)
        pictures.values.forEach { $0.request?.cancel() }
        (gifts, order, pictures) = ([:], [], [:])
        host?.handle("reset")
        host?.updateNow()
    }

    private func show(_ list: [ProfileGiftsContext.State.StarGift], worn: Int64?) {
        status = worn
        order = []
        for gift in list where gift.pinnedToTop {
            guard let unique = gift.gift.unique, !order.contains(unique.slug), pictures[unique.slug] != nil || picture(of: unique) else { continue }
            gifts[unique.slug] = gift
            order.append(unique.slug)
        }
        select()
    }

    private func picture(of gift: StarGift.UniqueGift) -> Bool {
        guard let context, let model = gift.itemFile.flatMap({ EmojiFrames.register(file: $0, context: context) }) else { return false }
        let file = isPlain ? nil : gift.attributes.lazy.compactMap { attribute -> TelegramMediaFile? in
            if case let .pattern(_, file, _) = attribute { return file }
            return nil
        }.first
        let pattern = file.flatMap { EmojiFrames.register(file: $0, context: context) }
        pictures[gift.slug] = Picture(model: model, pattern: pattern)
        let request = pattern.flatMap { pattern in
            EmojiFrames.firstFrame(key: pattern.key, size: CGSize(width: 64, height: 64)) { [weak self] image in
                Queue.mainQueue().async {
                    self?.pictures[gift.slug]?.symbol = image
                    self?.select()
                }
            }
        }
        pictures[gift.slug]?.request = request
        return true
    }

    private func select() {
        host?.handle("select", [.list(order.compactMap { slug in
            guard let unique = gifts[slug]?.gift.unique, let picture = pictures[slug] else { return nil }
            let tint = unique.attributes.lazy.compactMap { attribute -> PlatformColor? in
                if case let .backdrop(_, _, inner, _, _, _, _) = attribute { return theme.contentFilter.apply(PlatformColor(rgb: UInt32(bitPattern: inner))) }
                return nil
            }.first ?? .white
            let light = tint.sRGB
            return .record(["id": .string(String(unique.id)), "slug": .string(slug), "pinned": .bool(true), "source": .string("frames:" + picture.model.themedKey), "icon": .int(picture.symbol?.width ?? 0),
                            "tint": .string(tint.loomSRGBHex(uppercase: false)), "light": .list([light.redComponent, light.greenComponent, light.blueComponent].map { .double($0) })])
        }), status.map { .string(String($0)) } ?? .null])
        host?.updateNow()
    }

    func setNeedsRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.refresh()
        }
    }

    private func refresh() {
        guard let host else { return }
        let area = CGRect(origin: CGPoint(x: -blockFrame.minX, y: -blockFrame.minY), size: attached?.front.layer.bounds.size ?? .zero)
        host.handle("place", [.record([
            "shown": .bool(attached?.front.isShown ?? false), "scheduled": .bool(scheduledAnimateIn), "awake": .bool(transitionFraction < 1), "page": page,
            "scrolled": .bool(transitionFraction > 0), "scrolling": .bool(transitionFraction >= 0.05), "avatar": avatarFrame.loomValue, "area": area.loomValue, "width": .double(host.size.width),
            "colored": .bool(hasColoredProfile), "plain": .bool(isPlain), "glass": .bool(LoomShaders.shadesDocumentsOnGraphicsCard)
        ])])
        host.updateNow()
        followMusic(attached?.front.isShown == true && transitionFraction < 1 && !gifts.isEmpty && !isPlain && !Platform.current.accessibility.reduceMotion ? peer?.id : nil)
    }

    private func followMusic(_ peerId: EnginePeer.Id?) {
        guard musicPeerId != peerId else { return }
        musicPeerId = peerId
        music.changed = { [weak self] in self?.playSong() }
        guard let peerId, let context else {
            musicDisposable.set(nil)
            return music.setPlayer(nil)
        }
        musicDisposable.set((profileMusicPlayers(context, peerId) |> mapToSignal { $0?.playbackPlayer ?? .single(nil) }
            |> distinctUntilChanged(isEqual: { $0 === $1 }) |> deliverOnMainQueue).start(next: { [weak self] in self?.music.setPlayer($0) }))
    }

    private func playSong() {
        host?.handle("hear", [music.song(at: PlatformClock.now)])
    }

    private func lightClub() {
        guard let host, host.handle("shine"), let musicLighting else { return }
        guard case let .record(scene)? = host.value(of: "club"), let night = host.value(of: "night")?.asDouble else { return musicLighting(0, [:]) }
        musicLighting(night, scene)
    }

    private func lightAvatar() {
        let light = host?.value(of: "rim") ?? .null
        avatarRim?.set("light", light)
        attached?.showRim(light == .null ? nil : avatarRim, light)
        avatarRim?.updateNow()
    }

    private func present() {
        guard let context, let peer, let id = host?.value(of: "opened")?.asString, let gift = gifts[id] else { return }
        openGift?(context, peer, gift, giftsContext, ProfileGiftMorph(frame: { [weak self] in
            guard let self, attached != nil, let host, host.handle("morph", [.string(id)]), let frame = host.value(of: "morphFrame"), frame != .null else { return nil }
            return CGRect(frame).offsetBy(dx: blockFrame.minX, dy: blockFrame.minY)
        }, hold: { [weak self] held in
            self?.host?.handle("hold", [.string(id), .bool(held)])
            self?.host?.updateNow()
        }, landing: { [weak self] in
            guard let host = self?.host, host.handle("land", [.string(id)]), let landed = host.value(of: "landed")?.asString else { return nil }
            host.updateNow()
            return host.attachmentLayer(id: landed)
        }))
    }

    func willAnimateIn() {
        scheduledAnimateIn = true
        refresh()
    }

    func animateIn() {
        scheduledAnimateIn = false
        host?.handle("animateIn")
        refresh()
    }
}
