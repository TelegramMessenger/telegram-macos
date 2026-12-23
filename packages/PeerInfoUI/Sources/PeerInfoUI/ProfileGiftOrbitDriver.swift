import LoomAppKit
import FoundationUtils
import InlineStickerLayer
import InputDataUI
import LoomCore
import Colors
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme

private extension LoomRecord {
    func number(_ key: String) -> CGFloat {
        CGFloat(self[key]?.asFiniteDouble ?? 0)
    }

    func flag(_ key: String) -> Bool {
        self[key] == .bool(true)
    }

    func record(_ key: String) -> LoomRecord? {
        guard case let .record(fields)? = self[key] else { return nil }
        return fields
    }

    func point(_ x: String, _ y: String) -> CGPoint {
        CGPoint(x: number(x), y: number(y))
    }
}

private extension CGRect {
    var loomValue: Value {
        .record(["x": .double(minX), "y": .double(minY), "w": .double(width), "h": .double(height)])
    }
}

private final class ProfileGiftHostedLayer: LoomHostedLayer {
    let layer: CALayer

    init(_ layer: CALayer) {
        self.layer = layer
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        layer.superlayer?.allowsGroupOpacity = true
    }
}

final class ProfileGiftSprite {
    let root = SimpleLayer()
    var gift: ProfileGiftsContext.State.StarGift
    private let glass: ProfileGiftGlass?
    let plainSticker: Bool
    let sticker: InlineStickerItemLayer
    private var patternLayer: InlineStickerItemLayer?
    var symbolDidLoad: (() -> Void)?
    private let globe: ProfileGiftSparkles
    let lightColor: SIMD3<Float>
    let tint: String
    fileprivate lazy var hosted = ProfileGiftHostedLayer(glass == nil ? sticker : root)

    var isGlass: Bool { glass != nil }
    init?(context: any AccountContextProtocol, gift: ProfileGiftsContext.State.StarGift, look: LoomRecord) {
        guard let unique = gift.gift.unique else { return nil }
        var model: TelegramMediaFile?
        var pattern: TelegramMediaFile?
        var tint = PlatformColor.white
        for attribute in unique.attributes {
            if case let .model(_, file, _, _) = attribute {
                model = file
            } else if case let .pattern(_, file, _) = attribute {
                pattern = file
            } else if case let .backdrop(_, _, innerColor, _, _, _, _) = attribute {
                tint = theme.contentFilter.apply(PlatformColor(rgb: UInt32(bitPattern: innerColor)))
            }
        }
        guard let model else { return nil }
        plainSticker = LoomSkinHost.token("profileGiftGlass", screen: "peerinfo.root") == 0
        let glass = plainSticker ? nil : ProfileGiftGlass(tint: tint)
        self.gift = gift
        let light = tint.sRGB
        self.lightColor = SIMD3(Float(light.redComponent), Float(light.greenComponent), Float(light.blueComponent))
        let channel = { (value: CGFloat) in Int((min(max(value, 0), 1) * 255).rounded()) }
        self.tint = String(format: "#%02x%02x%02x", channel(light.redComponent), channel(light.greenComponent), channel(light.blueComponent))
        self.glass = glass
        let kind = look.record(plainSticker ? "plain" : glass == nil ? "bubble" : "glass") ?? [:]
        self.sticker = InlineStickerItemLayer(account: context.account, file: model, size: CGSize(width: kind.number("sticker"), height: kind.number("sticker")), playPolicy: .playCount(1))
        self.globe = ProfileGiftSparkles(count: Int(kind.number("sparkles")), seed: UInt64(bitPattern: unique.id))
        guard let glass else { return }
        sticker.contentsGravity = .resizeAspect
        glass.attach(to: root, sticker: sticker)
        if let pattern {
            let patternSize = kind.number("pattern")
            patternLayer = InlineStickerItemLayer(account: context.account, file: pattern, size: CGSize(width: patternSize, height: patternSize), playPolicy: .framesCount(1), contentDidUpdate: { [weak self, weak glass] image in
                if glass?.setSymbol(image) == true {
                    self?.symbolDidLoad?()
                }
            })
        }
    }

    func hideDrop() {
        if sticker.isPlayable == true { sticker.isPlayable = false }
        glass?.release()
    }

    private func updateStickerPlayback(_ placement: LoomRecord) {
        if placement.flag("plays") {
            if sticker.isPlayable != true {
                sticker.stopped = false
                sticker.isPlayable = true
            } else if sticker.stopped {
                sticker.playAgain()
            }
        } else if sticker.isPlayable == true && (placement.flag("halts") || sticker.playerState != .playing) {
            sticker.isPlayable = false
        }
    }

    func step(placement: LoomRecord, center: CGPoint, dt: Double, beat: Double) -> [Float] {
        updateStickerPlayback(placement)
        let stars = placement.record("stars") ?? [:]
        let grow = Double(stars.number("grow"))
        if stars.flag("step") {
            globe.step(dt: dt, center: center, radius: stars.number("stepRadius"), grow: grow)
        }
        return globe.packed(radius: stars.number("radius"), time: Double(placement.number("time")), grow: grow, beat: beat)
    }

    func updateGlass(_ moment: ProfileOrbitMoment, placement: LoomRecord, stars: [Float], scale: CGFloat, showsLens: Bool) {
        guard let glass, let layout = placement.record("sticker") else { return }
        let size = layout.number("size")
        sticker.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        sticker.position = layout.point("x", "y")
        sticker.setAffineTransform(CGAffineTransform(rotationAngle: layout.number("angle")))
        var lit = moment
        lit.glow = Double(placement.number("glow"))
        let rasterOffset = ProfileGiftGlass.rasterOffset(at: root.position, in: root.superlayer, scale: scale)
        glass.update(radius: placement.number("radius"), scale: scale, time: Double(placement.number("time")), moment: lit, stars: stars,
                     showsLens: showsLens, rasterOffset: rasterOffset)
    }
}

final class ProfileGiftOrbitPlanes {
    let sprites = LoomLayerHostSlot(plane: .content, name: "back")
    let back = LoomLayerHostSlot(plane: .pointer, name: "back")
    let front = LoomLayerHostSlot(plane: .foreground, name: "front")
    var avatarGroup: (() -> CALayer?)?
    var onAttach: ((Bool) -> Void)?

    init() {
        front.layer.masksToBounds = true
        if #available(macOS 10.15, *) {
            front.layer.cornerCurve = .continuous
        }
    }

    weak var driver: ProfileGiftOrbitDriver? {
        didSet {
            for slot in [sprites, back, front] {
                slot.probe = slot === sprites ? nil : "takes"
                slot.onChange = { [weak driver] in driver?.setNeedsRefresh() }
                slot.host = driver?.host
            }
            if (driver == nil) != (oldValue == nil) { onAttach?(driver != nil) }
        }
    }

    func layer(_ element: Element) -> LoomHostedLayer? {
        switch element.style.image {
        case "peerHeader:giftOrbit:front": return front
        case "peerHeader:giftOrbit:back": return back
        case "peerHeader:giftOrbit:sprites": return sprites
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
    let landing: () -> CALayer?
}

final class ProfileGiftOrbitDriver {
    static let source = LoomScreenSource.bundled(id: "peer.info.gift.orbit", bundle: .module)

    private let orbit = ProfileOrbit(ids: [], keepsHeldGiftCentered: true)
    private weak var planes: ProfileGiftOrbitPlanes?
    private var avatarRim: ProfileGiftDropLayer?
    private var loom: LoomLayerHost?
    private var sprites: [String: ProfileGiftSprite] = [:]
    private var displayLink: LoomFrameLink?
    private var transitionFraction: CGFloat = 1
    private var scheduledAnimateIn = false
    private var refreshScheduled = false
    private let music = ProfileGiftMusic()
    private let musicSubscription = MetaDisposable()
    private var musicPeerId: PeerId?
    private var giftsDisposable: Disposable?
    private var giftsContext: ProfileGiftsContext?
    private var context: (any AccountContextProtocol)?
    private var peer: EnginePeer?

    var avatarFrame: CGRect = .zero
    var blockFrame: CGRect = .zero {
        didSet {
            if blockFrame != oldValue, let planes, planes.driver === self { planes.sprites.hostFrame = blockFrame.isEmpty ? nil : blockFrame }
        }
    }
    var hasColoredProfile = false
    var musicLighting: ((CGFloat, CGRect, ProfileOrbitPulse, [Float]) -> Void)?
    var attachSticker: ((InlineStickerItemLayer) -> Void)?
    var openGift: ((any AccountContextProtocol, EnginePeer, StarGift.UniqueGift, ProfileGiftsContext.State.StarGift, ProfileGiftsContext?, ProfileGiftMorph) -> Void)?

    deinit {
        stopDisplayLink()
        giftsDisposable?.dispose()
        musicSubscription.dispose()
        loom?.layer.removeFromSuperlayer()
        loom?.foreground.removeFromSuperlayer()
        avatarRim?.removeFromSuperlayer()
    }

    var host: LoomLayerHost? {
        if loom == nil, let document = try? Self.source.bundledDocument() {
            let host = LoomLayerHost(document: document, layers: { [weak self] element in self?.hostedLayer(element) }, trust: .app, startsSources: false)
            _ = host.foreground
            host.onEmit = { [weak self] name, _ in self?.event(name) }
            loom = host
        }
        return loom
    }

    private var attached: ProfileGiftOrbitPlanes? {
        guard let planes, planes.driver === self else { return nil }
        return planes
    }

    var motionBounds: CGRect {
        guard let front = attached?.front, let origin = front.hostPoint(.zero) else { return .zero }
        return CGRect(origin: origin, size: front.layer.bounds.size)
    }

    private func facts() -> LoomRecord {
        let area = motionBounds
        guard let loom = host, loom.handle("facts", [
            .bool(attached?.front.isShown ?? false), .double(transitionFraction), .bool(scheduledAnimateIn), .double(avatarFrame.width), .double(avatarFrame.height),
            .double(area.width), .double(area.height), .int(sprites.count), .bool(orbit.isMoving)
        ]), let gate = record("gate") else { return [:] }
        orbit.reduceMotion = gate.flag("reduce")
        let cruise = Double(gate.number("cruise"))
        if orbit.cruise != cruise { orbit.cruise = cruise }
        return gate
    }

    func updateViewport(_ planes: ProfileGiftOrbitPlanes?, cornerRadius: CGFloat) {
        if self.planes !== planes || planes?.driver !== self {
            if let current = self.planes, current.driver === self { current.driver = nil }
            self.planes = planes
            planes?.driver = self
            planes?.sprites.hostFrame = blockFrame.isEmpty ? nil : blockFrame
            refresh()
        }
        if let front = planes?.front.layer, front.cornerRadius != cornerRadius {
            front.cornerRadius = cornerRadius
        }
    }

    private func spriteLayer(_ id: String) -> CALayer? {
        loom?.element(id: "giftOrbit:" + id)?.renderObject as? CALayer
    }

    private func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        let name = element.style.image
        for prefix in ["giftOrbit:glass:", "giftOrbit:sticker:"] where name.hasPrefix(prefix) {
            return sprites[String(name.dropFirst(prefix.count))]?.hosted
        }
        return nil
    }

    private func ensureAvatarRim() -> ProfileGiftDropLayer? {
        let group = attached?.avatarGroup?()
        if let avatarRim {
            if let group, avatarRim.superlayer !== group { group.addSublayer(avatarRim) }
            return avatarRim
        }
        guard ProfileGiftDropLayer.isAvailable else { return nil }
        let rim = ProfileGiftDropLayer(pass: .rim)
        rim.zPosition = 1
        rim.isHidden = true
        group?.addSublayer(rim)
        avatarRim = rim
        return rim
    }

    private func hideAvatarRim() {
        avatarRim?.isHidden = true
        avatarRim?.clear()
    }

    private func record(_ name: String) -> LoomRecord? {
        guard case let .record(fields)? = loom?.value(of: name) else { return nil }
        return fields
    }

    private func event(_ name: String) {
        guard name == "touch" else { setNeedsRefresh(); return }
        guard let touch = record("touch") else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let translation = CGSize(width: touch.number("dx"), height: touch.number("dy"))
        switch touch["phase"]?.asString {
        case "open":
            if let id = touch["id"]?.asString, let sprite = sprites[id], isLive(id) { present(sprite, id: id) }
            return
        case "grab":
            _ = orbit.drag(translation: .zero, from: touch.point("x", "y"), now: now)
        case "drag":
            _ = orbit.drag(translation: translation, from: touch.point("x", "y"), now: now)
        case "release":
            let outcome = orbit.release(translation: translation, velocity: CGSize(width: touch.number("vx"), height: touch.number("vy")), now: now, wasDragged: touch.flag("dragged"))
            refresh()
            if touch.flag("opens"), case let .tapped(id)? = outcome, let sprite = sprites[id] {
                present(sprite, id: id)
            }
            return
        default:
            return
        }
        refresh()
    }

    func update(context: any AccountContextProtocol, giftsContext: ProfileGiftsContext, peer: EnginePeer, avatarTransitionFraction: CGFloat) {
        transitionFraction = avatarTransitionFraction
        if self.context !== context {
            stopMusic()
        }
        self.context = context
        if self.giftsContext !== giftsContext || self.peer?.id != peer.id {
            giftsDisposable?.dispose()
            orbit.cancelTouch()
            _ = loom?.handle("cancel")
            self.giftsContext = giftsContext
            self.peer = peer
            let peerId = peer.id
            giftsDisposable = combineLatest(
                queue: Queue.mainQueue(),
                giftsContext.state,
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> map { peer -> Int64? in
                    if case let .starGift(id, _, _, _, _, _, _, _, _) = peer?._asPeer().emojiStatus?.content {
                        return id
                    }
                    return nil
                }
                |> distinctUntilChanged
            ).start(next: { [weak self] state, giftStatusId in
                self?.updateGifts(state.gifts, excluding: giftStatusId)
            })
        }
        refresh()
    }

    func resetGifts() {
        guard giftsContext != nil else { return }
        transitionFraction = 1
        giftsDisposable?.dispose()
        giftsDisposable = nil
        giftsContext = nil
        context = nil
        peer = nil
        orbit.cancelTouch()
        orbit.setIds([])
        sprites.removeAll()
        _ = loom?.handle("reset")
        loom?.updateNow()
        refresh()
    }

    private func updateGifts(_ gifts: [ProfileGiftsContext.State.StarGift], excluding statusId: Int64?) {
        guard let context, let loom = host else { return }
        let raw: [Value] = gifts.enumerated().compactMap { index, gift in
            guard let unique = gift.gift.unique else { return nil }
            return .record(["index": .int(index), "id": .string(String(unique.id)), "slug": .string(unique.slug),
                            "pinned": .bool(gift.pinnedToTop), "existing": .bool(sprites[unique.slug] != nil), "file": .bool(unique.itemFile != nil)])
        }
        guard loom.handle("select", [.list(raw), statusId.map { .string(String($0)) } ?? .null]),
              let selection = record("selection") else { return }
        var ids: [String] = []
        for index in selection["items"]?.asList?.compactMap(\.asInt) ?? [] where gifts.indices.contains(index) {
            let gift = gifts[index]
            guard let id = gift.gift.unique?.slug else { continue }
            if let existing = sprites[id] {
                existing.gift = gift
            } else {
                guard let look = record("look"), let sprite = ProfileGiftSprite(context: context, gift: gift, look: look) else { continue }
                sprite.symbolDidLoad = { [weak self] in self?.refresh() }
                attachSticker?(sprite.sticker)
                sprites[id] = sprite
            }
            ids.append(id)
        }
        orbit.setIds(ids)
        if !orbit.hasTouch { _ = loom.handle("cancel") }
        if !facts().flag("shows") {
            let seen = Set(selection["seen"]?.asList?.compactMap(\.asString) ?? [])
            for id in Set(sprites.keys).subtracting(seen) {
                sprites.removeValue(forKey: id)
            }
        }
        refresh()
    }

    private func stopMusic() {
        guard musicPeerId != nil else { return }
        musicPeerId = nil
        musicSubscription.set(nil)
        music.reset()
    }

    private func updateMusicSubscription(_ gate: LoomRecord) {
        guard gate.flag("music"), let context, let peer else {
            stopMusic()
            return
        }
        guard musicPeerId != peer.id else { return }
        stopMusic()
        musicPeerId = peer.id
        let subscription = MetaDisposable()
        musicSubscription.set(subscription)
        subscription.set((PeerInfoUIHooks.shared.profileMusicPlayback(context, peer.id)
        |> distinctUntilChanged(isEqual: { $0 === $1 })
        |> deliverOnMainQueue).start(next: { [weak self] player in
            self?.music.setPlayer(player)
        }))
    }

    func setNeedsRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    private func refresh() {
        let gate = facts()
        updateMusicSubscription(gate)
        if gate.flag("cancels") {
            if orbit.hasTouch { orbit.cancelTouch() }
            if let loom, loom.value(of: "pointer") != .null { _ = loom.handle("cancel") }
        }
        render(dt: 0, gate: gate)
        guard record("gate")?.flag("runs") == true else {
            stopDisplayLink()
            return
        }
        guard displayLink == nil else { return }
        displayLink = LoomScreenFrames.shared.link { [weak self] dt in
            guard let self else { return }
            self.render(dt: Double(dt), gate: self.facts())
            if self.record("gate")?.flag("runs") != true { self.stopDisplayLink() }
        }
    }

    private func momentValue(_ moment: ProfileOrbitMoment, sprite: ProfileGiftSprite) -> Value {
        let light = sprite.lightColor
        return .record([
            "id": .string(moment.id), "x": .double(moment.position.x), "y": .double(moment.position.y), "z": .double(moment.z),
            "radius": .double(moment.radius), "pullX": .double(moment.pull.width), "pullY": .double(moment.pull.height),
            "squashX": .double(moment.squash.width), "squashY": .double(moment.squash.height),
            "glow": .double(moment.glow), "grow": .double(moment.grow), "glass": .bool(sprite.isGlass), "plain": .bool(sprite.plainSticker), "playing": .bool(moment.isPlaying), "tint": .string(sprite.tint),
            "r": .double(Double(light.x)), "g": .double(Double(light.y)), "b": .double(Double(light.z))
        ])
    }

    private var satellites: Value {
        .list(orbit.satellites.map { s in
            .record(["id": .string(s.id), "x": .double(s.position.x), "y": .double(s.position.y), "z": .double(s.position.z),
                     "radius": .double(s.radius), "grab": .bool(!s.leaving && s.presence > 0.5)])
        })
    }

    private func floats(_ name: String) -> [Float] {
        (loom?.value(of: name)?.asList ?? []).map { Float($0.asFiniteDouble ?? 0) }
    }

    private func render(dt: Double, gate: LoomRecord) {
        let group = attached?.avatarGroup?()
        guard gate.flag("shows"), let loom else {
            for sprite in sprites.values { sprite.hideDrop() }
            if let loom, loom.value(of: "placements") != .list([]) {
                loom.set("placements", .list([]))
                loom.updateNow()
            }
            hideAvatarRim()
            group?.sublayerTransform = CATransform3D.identity
            musicLighting?(0, .zero, .silence, [])
            return
        }
        let area = motionBounds
        let now = ProcessInfo.processInfo.systemUptime
        let pulse = music.step(dt: dt, now: now)
        guard loom.handle("prepare", [.double(loom.size.width), avatarFrame.loomValue, area.loomValue, .double(transitionFraction),
                                      .double(music.club), .double(pulse.ripple(delay: 0)), .bool(hasColoredProfile)]),
              let prepared = record("prepared"), let bounds = prepared.record("bounds") else { return }
        orbit.bounds = CGRect(x: bounds.number("x"), y: bounds.number("y"), width: bounds.number("w"), height: bounds.number("h"))
        orbit.center = .zero
        orbit.avatarRadius = prepared.number("avatarRadius")
        if let group {
            let beat = PeerInfoAvatarScale.transform(prepared.number("beatScale"), size: group.bounds.size, anchorPoint: group.anchorPoint)
            group.sublayerTransform = .init(m11: beat.a, m12: beat.b, m13: 0, m14: 0, m21: beat.c, m22: beat.d, m23: 0, m24: 0, m31: 0, m32: 0, m33: 1, m34: 0, m41: beat.tx, m42: beat.ty, m43: 0, m44: 1)
        }
        var orbitPulse = pulse
        orbitPulse.on *= Double(prepared.number("groove"))
        let moments = orbit.step(dt: gate.flag("freezes") ? 0 : dt, now: now, pulse: orbitPulse)
        let input = moments.compactMap { moment in sprites[moment.id].map { momentValue(moment, sprite: $0) } }
        guard loom.handle("frame", [.double(now), .list(input), satellites, .bool(orbit.isMoving)]) else { return }
        var placements: [String: LoomRecord] = [:]
        for case let .record(fields) in loom.value(of: "placements")?.asList ?? [] {
            if let id = fields["id"]?.asString { placements[id] = fields }
        }
        let front = attached?.front.layer
        var glasses: [(ProfileGiftSprite, ProfileOrbitMoment, LoomRecord, [Float])] = []
        var bubbles: [(String, [Float])] = []
        for moment in moments {
            guard let sprite = sprites[moment.id], let placement = placements[moment.id] else { continue }
            guard placement.flag("drawn") else {
                sprite.hideDrop()
                continue
            }
            let point = placement.point("x", "y")
            let center = placement.flag("back") || front == nil ? point : front!.convert(point, from: loom.layer)
            let stars = sprite.step(placement: placement, center: center, dt: dt, beat: moment.beat)
            if sprite.isGlass {
                glasses.append((sprite, moment, placement, stars))
            } else {
                bubbles.append((moment.id, stars))
            }
        }
        _ = loom.handle("sparkle", [.list(bubbles.map { .string($0.0) }), .list(bubbles.map { .list($0.1.map { .double(Double($0)) }) })])
        loom.updateNow()
        let scale = attached?.front.scale ?? 2
        for (sprite, moment, placement, stars) in glasses {
            sprite.updateGlass(moment, placement: placement, stars: stars, scale: scale, showsLens: gate.flag("lens"))
        }
        let lights = floats("lights")
        if lights.isEmpty {
            hideAvatarRim()
        } else if let avatarRim = ensureAvatarRim(), let rim = prepared.record("rim") {
            avatarRim.isHidden = false
            avatarRim.opacity = Float(rim.number("opacity"))
            avatarRim.updateRim(frame: CGRect(x: rim.number("x"), y: rim.number("y"), width: rim.number("w"), height: rim.number("h")),
                                radius: rim.number("radius"), scale: scale, lights: lights)
        }
        musicLighting?(prepared.number("night"), avatarFrame, music.lightingPulse, floats("clubLights"))
        for id in Set(sprites.keys).subtracting(moments.map(\.id)) {
            sprites.removeValue(forKey: id)
        }
    }

    private func present(_ sprite: ProfileGiftSprite, id: String) {
        guard let context, let peer, let unique = sprite.gift.gift.unique else { return }
        let morph = ProfileGiftMorph(frame: { [weak self, weak sprite] in
            guard let self, let sprite else { return nil }
            return self.morphFrame(sprite, id: id)
        }, hold: { [weak self, weak sprite] held in
            self?.hold(sprite, id: id, held: held)
        }, landing: { [weak self, weak sprite] in
            guard let self, let sprite, self.sprites[id] === sprite, let loom = self.loom else { return nil }
            loom.handle("land", [.string(id)])
            loom.updateNow()
            return self.spriteLayer(id)
        })
        openGift?(context, peer, unique, sprite.gift, giftsContext, morph)
    }

    private func isLive(_ id: String) -> Bool {
        orbit.satellites.contains(where: { $0.id == id && !$0.leaving })
    }

    private func morphFrame(_ sprite: ProfileGiftSprite, id: String) -> CGRect? {
        guard sprites[id] === sprite, let layer = spriteLayer(id), let host = layer.superlayer, let container = attached?.sprites.layer, let loom,
              loom.handle("morph", [.string(id), .bool(isLive(id))]), loom.value(of: "morphable") == .bool(true) else { return nil }
        return container.convert(layer.frame, from: host)
    }

    private func hold(_ sprite: ProfileGiftSprite?, id: String, held: Bool) {
        if let loom = host, loom.handle("hold", [.string(id), .bool(held), .bool(isLive(id)), .bool(sprite != nil)]) {
            orbit.cruise = Double(record("gate")?.number("cruise") ?? 0)
        }
        refresh()
    }

    func willAnimateIn() {
        scheduledAnimateIn = true
        refresh()
    }

    func animateIn() {
        scheduledAnimateIn = false
        refresh()
        guard let loom, loom.handle("animateIn", [.double(ProcessInfo.processInfo.systemUptime)]), loom.value(of: "intro") != .null else { return }
        refresh()
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }
}
