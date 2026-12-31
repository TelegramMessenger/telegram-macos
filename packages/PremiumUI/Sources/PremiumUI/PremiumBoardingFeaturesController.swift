import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import PlatformServices
import SceneEffects
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public final class PremiumFeaturePages: LoomBoundLibrary {
    private let context: any AccountContextProtocol, configuration: PremiumPromoConfiguration, size: CGSize, back: () -> Void
    private let frames: [[FrameSourceRegistration?]], accept: ((LoomCall) -> Void)?
    private lazy var rain = Hosts.current.textureEffect(vertex: "matrixVertex", fragment: "matrixFragment",
        images: ["chars.png", "random.jpg"], opacity: 0.6) { width, height, scale, elapsed in
        DataRain.frame(width: width, height: height, scale: scale, elapsed: elapsed,
                       reduceMotion: Platform.current.accessibility.reduceMotion)
    }

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let configuration: PremiumPromoConfiguration = arguments.native("configuration"),
              let size: CGSize = arguments.native("size"), let back: () -> Void = arguments.native("back") else { return nil }
        (self.context, self.configuration, self.size, self.back) = (context, configuration, size, back)
        let files = (arguments.native("stickers") as [TelegramMediaFile]? ?? []).prefix(15), engine = context.engine
        frames = [files.map { file in
            let id = file.fileId.id
            return FrameSource.shared?.register(EmojiFrames.resolved(EmojiFrames.descriptor(fileId: id, file: file), fileId: id, file: file, resource: file.resource, engine: { engine }))
        }, files.map { EmojiFrames.registerEffect(of: $0, engine: engine) }]
        accept = arguments.native("accept")
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let keys = frames.map { Value.list($0.map { .string($0.map { theme.contentFilter.marking($0.key) } ?? "") }) }
        screen.state.merge([
            "stickers": keys[0], "stickerEffects": keys[1],
            "viewportWidth": .int(Int(size.width)), "viewportHeight": .int(Int(size.height)),
        ]) { $1 }
        screen.libraries = LoomTelegramLibraries.requests { [back, accept] command, _, call in
            if command == "accept", let accept { return accept(call) }
            if command == "back" { back() }
            call.reply(.null)
        }
        screen.media = { [context, configuration] element, changed in
            let name = element.style.image
            guard name.hasPrefix("premiumVideo:"), case let .record(options) = element.style.playback else { return nil }
            let control = PremiumFeatureNativeControl(timestamp: options["clock"]?.isTruthy == true ? changed : nil)
            control.play(context: context, file: configuration.videos[String(name.dropFirst("premiumVideo:".count))])
            return control
        }
        screen.layers = { [weak self] in $0.image == "premiumScene:dataRain" ? self?.rain : nil }
    }

    public func attach(_ screen: LoomScreenController) {
        screen._frameRect = NSRect(origin: .zero, size: size)
        screen.isEmbeddedPage = true
    }
}
