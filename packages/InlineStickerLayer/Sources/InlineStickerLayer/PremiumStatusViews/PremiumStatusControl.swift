import InputDataUI
import LoomCore
import PlatformServices; import Colors; import FoundationUtils
import LoomUI
import TelegramCore
import Foundation
import SwiftSignalKit
import TelegramUtils
import TelegramTheme

func loomAppTheme() -> LoomTheme {
    InputDataUIHooks.loomEnvironment(theme)?.context.theme ?? .light
}

func bundledStatusDocument(_ name: String) -> Document? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? Document(data: data, limits: .bundled)
}

public final class PremiumStatusLayer: LoomFixedLayer {
    public var nativeContent: LoomHostLayer { layer }
    private static var document: Document? { PremiumStatusPresentation.document }

    public let layer = SimpleLayer()
    private let host: LoomLayerHost?
    private let lookup = MetaDisposable()
    private var requested: String?
    private var frame: EmojiFrameRegistration?
    private let peerObservation = PremiumStatusPeerObservation()
    private var lite = false
    private var playing = false

    var presentation: PremiumStatusPresentation?
    var onUpdate: (() -> Void)?

    deinit { lookup.dispose() }

    public init() {
        host = Self.document.map { LoomLayerHost(document: $0, theme: loomAppTheme(), trust: .app, startsSources: false, rendersInitially: false) }
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        layer.isOpaque = true
        layer.edgeAntialiasingMask = []
        if #available(macOS 10.15, *) {
            layer.cornerCurve = .continuous
        }
        if let host {
            host.sizesToFit = true
            layer.addSublayer(host.layer)
        }
    }

    public var size: CGSize { layer.bounds.size }

    public func set(_ peer: EngineRawPeer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, color: PlatformColor?, isSelected: Bool, isBig: Bool, animated: Bool, playTwice: Bool = true, isLite: Bool, autoupdate: Bool = true) {
        lite = isLite || Platform.current.accessibility.reduceMotion
        presentation = PremiumStatusPresentation.forPeer(peer, left: left)
        if let host {
            var giftColor = ""
            if let status = peer.emojiStatus, case let .starGift(_, _, _, _, _, innerColor, _, _, _) = status.content {
                giftColor = theme.contentFilter.apply(PlatformColor(UInt32(innerColor))).loomSRGBHex(uppercase: true)
            }
            let sourceKey = "\(ObjectIdentifier(account).hashValue):\(inlinePacksContext.map { ObjectIdentifier($0).hashValue } ?? 0)"
            let next: Value = .record(LoomRecord([
                "mask": .double(Double(PremiumStatusPresentation.mask(peer, left: left))),
                "statusFile": .string(peer.emojiStatus.map { "\($0.fileId)" } ?? ""),
                "verificationFile": .string(peer.verificationIconFileId.map { "\($0)" } ?? ""),
                "giftColor": .string(giftColor),
                "selected": .bool(isSelected),
                "big": .bool(isBig),
                "playTwice": .bool(playTwice),
                "color": .string(color?.loomSRGBHex(uppercase: true) ?? ""),
                "animated": .bool(animated),
                "source": .string(sourceKey), "still": .bool(lite),
            ]))
            host.theme = loomAppTheme()
            host.handle("prepare", [next])
            host.updateNow()
            host.handle("update", [next])
            resolve(account, inlinePacksContext, source: sourceKey)
            host.updateNow()
            let size = host.layer.bounds.size
            if layer.bounds.size != size {
                layer.bounds = CGRect(origin: .zero, size: size)
            }
        }
        updatePlayback()
        onUpdate?()

        peerObservation.update(peer: peer, account: account, enabled: autoupdate) { [weak self] updated in
            self?.set(updated, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: isLite, autoupdate: autoupdate)
        }
    }

    private func resolve(_ account: Account, _ packs: InlineStickersContext?, source: String) {
        guard case let .record(sticker)? = host?.value(of: "sticker"), let id = sticker["fileId"]?.asString, let fileId = Int64(id) else {
            lookup.set(nil)
            requested = nil
            frame = nil
            return
        }
        let request = source + ":" + id
        guard requested != request else { return }
        requested = request
        frame = nil
        let engine = TelegramEngine(account: account)
        let files = packs?.load(fileId: fileId) ?? (engine.stickers.resolveInlineStickers(fileIds: [fileId]) |> map { $0[fileId] })
        lookup.set((files |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, self.requested == request, let host = self.host else { return }
            self.frame = file.flatMap { EmojiFrames.register(file: $0, engine: engine) }
            host.set("file", .record([
                "id": .string(id), "found": .bool(file != nil), "key": .string(self.frame?.key ?? ""),
                "still": .bool(self.frame?.kind == .stillImage),
                "defaultPack": .bool(isDefaultStatusesPackId(file?.emojiReference)), "paintToText": .bool(file?.paintToText ?? false)
            ]))
            host.updateNow()
        }))
    }

    private func updatePlayback() {
        guard let host else { return }
        let playable = isPlayable && !lite
        host.playsMedia = playable
        if playing != playable {
            playing = playable
            host.set("playing", .bool(playable))
            host.updateNow()
        }
    }

    private(set) var isPlayable = false

    public var playsMedia: Bool { true }

    public func setPlayable(_ playable: Bool) {
        guard playable != isPlayable else { return }
        isPlayable = playable
        updatePlayback()
    }

    public static func layer(_ peer: EngineRawPeer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, isSelected: Bool, isBig: Bool = false, playTwice: Bool = false, color: PlatformColor? = nil, cached: PremiumStatusLayer?, animated: Bool, autoupdate: Bool = true) -> PremiumStatusLayer? {
        guard PremiumStatusControl.hasControl(peer, left: left) else {
            return nil
        }
        let current = cached ?? PremiumStatusLayer()
        current.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: isLite(.emoji), autoupdate: autoupdate)
        return current
    }
}

public final class PremiumStatusControl {
    public static func prefetch() { PremiumStatusPresentation.prefetch() }

    public static func accessibilityTrustLabel(_ peer: EngineRawPeer) -> String? {
        PremiumStatusPresentation.forPeer(peer, left: false).trust.localized
    }

    public static func badge(_ peer: EngineRawPeer) -> PremiumStatusBadge? {
        PremiumStatusPresentation.forPeer(peer, left: false).badge
    }

    public static func hasControl(_ peer: EngineRawPeer, left: Bool) -> Bool {
        PremiumStatusPresentation.forPeer(peer, left: left).shown
    }
    public static func controlSize(_ peer: EngineRawPeer, _ isBig: Bool, left: Bool) -> CGSize? {
        PremiumStatusPresentation.forPeer(peer, left: left).size(big: isBig)
    }
}
