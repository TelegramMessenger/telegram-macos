import LoomCore
import LoomAppKit; import Colors; import FoundationUtils
import LoomUI
import TelegramCore
import Postbox
import QuartzCore
import AppKit
import TelegramUtils
import TelegramTheme

public struct InlineStickerLayerHooks {
    public let loomTheme: () -> LoomTheme

    public init(loomTheme: @escaping () -> LoomTheme) {
        self.loomTheme = loomTheme
    }

    public private(set) static var shared = InlineStickerLayerHooks(loomTheme: { .light })

    public static func install(_ hooks: InlineStickerLayerHooks) {
        shared = hooks
        PremiumStatusPresentation.prefetch()
    }
}

func bundledStatusDocument(_ name: String) -> Document? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Loom"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? Document(data: data, limits: .bundled)
}

func loomHexColor(_ color: NSColor) -> String {
    guard let rgb = color.usingColorSpace(.sRGB) else { return "#000000FF" }
    func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent), byte(rgb.alphaComponent))
}

public final class StarsEffectLayer {
    private static let document = bundledStatusDocument("peer.status.stars")
    public let layer: CALayer = SimpleLayer()
    private let host: LoomLayerHost?

    public var isPlaying: Bool = true {
        didSet {
            if isPlaying != oldValue {
                host?.set("playing", .bool(isPlaying))
                host?.updateNow()
            }
        }
    }

    public init() {
        host = Self.document.map { LoomLayerHost(document: $0, theme: InlineStickerLayerHooks.shared.loomTheme(), trust: .app, startsSources: false, rendersInitially: false) }
        layer.masksToBounds = false
        if let host {
            layer.addSublayer(host.layer)
        }
    }

    public convenience init(color: CGColor, size: CGSize, frame: CGRect) {
        self.init()
        layer.frame = frame
        update(color: NSColor(cgColor: color) ?? .white, size: size)
    }

    public func update(color: NSColor, size: CGSize) {
        guard let host else { return }
        host.theme = InlineStickerLayerHooks.shared.loomTheme()
        host.size = size
        host.set("stars", .record(LoomRecord(["color": .string(loomHexColor(theme.contentFilter.apply(color))), "side": .double(Double(size.width))])))
        host.updateNow()
    }
}

private final class StatusEmojiLayer: LoomHostedLayer {
    private let sticker: InlineStickerItemLayer

    init(_ sticker: InlineStickerItemLayer) {
        self.sticker = sticker
        sticker.isPlayable = false
    }

    var layer: CALayer { sticker }

    var playsMedia: Bool { true }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable
    }
}

public final class PremiumStatusLayer: NSObject {
    private static var document: Document? { PremiumStatusPresentation.document }

    public let layer: CALayer = SimpleLayer()
    private let host: LoomLayerHost?
    private var source: (account: Account, inlinePacksContext: InlineStickersContext?)?
    private weak var sticker: InlineStickerItemLayer?
    private var stickerLoops = false
    private let peerObservation = PremiumStatusPeerObservation()
    private var lite = false
    private var playing = false

    var presentation: PremiumStatusPresentation?
    var onUpdate: (() -> Void)?

    public weak var visibilityView: NSView? {
        didSet { sticker?.superview = visibilityView }
    }

    public override init() {
        host = Self.document.map { LoomLayerHost(document: $0, theme: InlineStickerLayerHooks.shared.loomTheme(), trust: .app, startsSources: false, rendersInitially: false) }
        super.init()
        layer.anchorPoint = .zero
        layer.masksToBounds = false
        layer.isOpaque = true
        layer.edgeAntialiasingMask = []
        if #available(macOS 10.15, *) {
            layer.cornerCurve = .continuous
        }
        if let host {
            host.sizesToFit = true
            host.hostedLayers = { [weak self] element in self?.makeSticker(element) }
            layer.addSublayer(host.layer)
        }
    }

    public var size: CGSize { layer.bounds.size }

    public func set(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, color: NSColor?, isSelected: Bool, isBig: Bool, animated: Bool, playTwice: Bool = true, isLite: Bool, autoupdate: Bool = true) {
        lite = isLite
        presentation = PremiumStatusPresentation.forPeer(peer, left: left)
        if let host {
            source = (account, inlinePacksContext)
            var giftColor = ""
            if let status = peer.emojiStatus, case let .starGift(_, _, _, _, _, innerColor, _, _, _) = status.content {
                giftColor = loomHexColor(theme.contentFilter.apply(NSColor(UInt32(innerColor))))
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
                "color": .string(color.map(loomHexColor) ?? ""),
                "animated": .bool(animated),
                "source": .string(sourceKey),
            ]))
            host.theme = InlineStickerLayerHooks.shared.loomTheme()
            host.handle("prepare", [next])
            host.updateNow()
            host.handle("update", [next])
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

    private func makeSticker(_ element: Element) -> LoomHostedLayer? {
        let parts = element.style.image.split(separator: ":")
        guard parts.count == 5, parts[0] == "statusEmoji", let fileId = Int64(parts[1]), let width = Double(parts[3]), let height = Double(parts[4]),
              let source, let host else { return nil }
        let loops = parts[2] == "1"
        let tint = NSColor(cgColor: host.theme.color(element.style.tint, default: "accent")) ?? theme.colors.accent
        let previous = sticker?.fileId == fileId ? sticker : nil
        let current = InlineStickerItemLayer(account: source.account, inlinePacksContext: source.inlinePacksContext,
                                             emoji: .init(fileId: fileId, file: previous?.file, emoji: ""), size: NSSize(width: width, height: height),
                                             playPolicy: loops ? .loop : .playCount(2), checkStatus: true, getColors: { file in
            guard isDefaultStatusesPackId(file.emojiReference) || file.paintToText else { return [] }
            return [.init(keyPath: "", color: tint)]
        })
        current.stopped = previous != nil && stickerLoops == loops ? previous?.stopped ?? false : false
        current.superview = visibilityView
        current.fileDidUpdate = { [weak self, weak current] file in
            guard let self, let current, self.sticker === current else { return }
            self.publishFile(fileId, file)
        }
        sticker?.fileDidUpdate = nil
        sticker = current
        stickerLoops = loops
        if current.hasFileResolutionResult {
            DispatchQueue.main.async { [weak self, weak current] in
                guard let self, let current, self.sticker === current else { return }
                self.publishFile(fileId, current.file)
            }
        }
        return StatusEmojiLayer(current)
    }

    private func publishFile(_ fileId: Int64, _ file: TelegramMediaFile?) {
        guard let host else { return }
        host.set("file", .record(LoomRecord([
            "id": .string("\(fileId)"),
            "found": .bool(file != nil),
            "defaultPack": .bool(isDefaultStatusesPackId(file?.emojiReference)),
            "paintToText": .bool(file?.paintToText ?? false),
        ])))
        host.updateNow()
    }

    private func updatePlayback() {
        guard let host else { return }
        let playable = externalPlayable && !playbackSuspended && !lite
        host.playsMedia = playable
        if playing != playable {
            playing = playable
            host.set("playing", .bool(playable))
            host.updateNow()
        }
    }

    public var playbackSuspended = false { didSet { updatePlayback() } }
    private var externalPlayable: Bool = false

    public var playsMedia: Bool { true }

    public func setPlayable(_ playable: Bool) {
        guard playable != externalPlayable else { return }
        externalPlayable = playable
        updatePlayback()
    }

    public static func layer(_ peer: Peer, account: Account, inlinePacksContext: InlineStickersContext?, left: Bool, isSelected: Bool, isBig: Bool = false, playTwice: Bool = false, color: NSColor? = nil, cached: PremiumStatusLayer?, animated: Bool, autoupdate: Bool = true) -> PremiumStatusLayer? {
        guard PremiumStatusControl.hasControl(peer, left: left) else {
            return nil
        }
        let current = cached ?? PremiumStatusLayer()
        current.set(peer, account: account, inlinePacksContext: inlinePacksContext, left: left, color: color, isSelected: isSelected, isBig: isBig, animated: animated, playTwice: playTwice, isLite: TelegramUtilsHooks.shared.isLite(.emoji), autoupdate: autoupdate)
        return current
    }
}

public final class PremiumStatusControl {
    public static func accessibilityTrustLabel(_ peer: Peer) -> String? {
        PremiumStatusPresentation.forPeer(peer, left: false).trust.localized
    }

    public static func accessibilityLabel(_ peer: Peer, left: Bool) -> String? {
        PremiumStatusPresentation.forPeer(peer, left: left).label.localized
    }

    public static func hasControl(_ peer: Peer, left: Bool) -> Bool {
        PremiumStatusPresentation.forPeer(peer, left: left).shown
    }
    public static func controlSize(_ peer: Peer, _ isBig: Bool, left: Bool) -> NSSize? {
        PremiumStatusPresentation.forPeer(peer, left: left).size(big: isBig)
    }
}
