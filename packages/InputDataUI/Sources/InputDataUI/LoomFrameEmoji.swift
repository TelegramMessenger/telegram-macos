import Colors; import LoomApp
import LoomUI
import PlatformServices
import TelegramContext
import TelegramCore
import TelegramUtils

public final class LoomFrameEmoji: LoomHostedArtwork {
    private static let document = try? LoomScreenSource.bundled(id: "media.emoji", bundle: .module).bundledDocument()
    private let page: LoomLayerHost
    private var frames: EmojiFrameRegistration?
    private var find: ((PlatformHost) -> Void)?, respectsLiteMode = true

    public init?(_ fileId: Int64, file: TelegramMediaFile? = nil, size: CGSize, ink: PlatformColor, context: any AccountContextProtocol,
                 tinted: Bool = false, once: Bool = false, still: Bool = false, ofScreen: Bool = false, respectsLiteMode: Bool = true) {
        guard let document = Self.document, size.width > 0, size.height > 0 else { return nil }
        page = LoomLayerHost(document: document, size: size, trust: .app, startsSources: false, rendersInitially: false)
        let layer = SimpleLayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.addSublayer(page.layer)
        super.init(layer)
        self.respectsLiteMode = respectsLiteMode
        let show: (TelegramMediaFile?) -> Void = { [weak self, weak context] file in
            guard let self, let context else { return }
            frames = EmojiFrames.register(fileId: fileId, file: file, context: context, explicitColor: tinted ? ink : nil)
            let pixels = file?.dimensions
            let wide: Value = pixels.map { .int(Int($0.width)) } ?? .null, high: Value = pixels.map { .int(Int($0.height)) } ?? .null
            page.handle("showSticker", [.record([
                "key": .string(frames?.key ?? ""), "width": .double(size.width), "height": .double(size.height), "pixelWidth": wide, "pixelHeight": high,
                "inline": .bool(false), "once": .bool(once), "still": .bool(still), "fallback": .bool(false), "ink": .string(ink.loomSRGBHex()),
            ])])
            page.updateNow()
        }
        if !ofScreen { show(file) } else { find = { [weak self] view in
            guard let file = LoomStickerFiles.owner(of: view)?.file(id: fileId) else { return }
            self?.find = nil
            show(file)
        } }
    }

    public override func hostChanged() { if let view = attachedHost as? PlatformHost { find?(view) } }

    public override func playbackChanged() {
        let plays = isPlayable && !(respectsLiteMode && isLite(.emoji))
        page.playsMedia = plays
        page.set("playing", .bool(plays))
        page.updateNow()
    }
}
