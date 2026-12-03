import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramMedia
import WalletContext
import InlineStickerLayer
import UniqueGiftRenderer
import UniqueGiftBackground
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletCollectibleHeroLoom {
    struct Content: Equatable {
        let collectible: WalletContext.Collectible
        let gift: Bool
        let image: WalletNftFile?
        let lottie: WalletNftFile?
    }

    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let artworkRequest = MetaDisposable()
    private let artworkUpdates = ValuePromise<Value>(.null, ignoreRepeated: true)
    private var content: Content?
    private var image: TelegramMediaWebFile?
    private var lottie: TelegramMediaWebFile?
    private(set) var artwork = WalletCollectibleArtwork()
    private var revision = 0
    private weak var model: WalletCollectibleModelHost?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, content: Content?) {
        self.context = context
        self.environment = environment
        artworkUpdates.set(record)
        update(content)
    }

    deinit {
        artworkRequest.dispose()
    }

    func update(_ content: Content?) {
        guard self.content != content else { return }
        artworkRequest.set(nil)
        self.content = content
        image = walletCollectibleWebFile(content?.image)
        lottie = walletCollectibleWebFile(content?.lottie)
        apply(WalletCollectibleArtwork())
        guard let content, content.gift else { return }
        artworkRequest.set((WalletCollectibleArtworks.shared.artwork(content.collectible, context: context)
        |> deliverOnMainQueue).start(next: { [weak self] artwork in
            guard let self, self.content == content else { return }
            self.apply(artwork)
        }))
    }

    private func apply(_ artwork: WalletCollectibleArtwork) {
        self.artwork = artwork
        revision &+= 1
        model?.set(artwork.modelFile.flatMap(walletDecodedMediaFile))
        artworkUpdates.set(record)
    }

    private static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        return String(format: "#%02x%02x%02x", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }

    private var record: Value {
        let gift = content?.gift == true
        let tint = artwork.styleSource.map { theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.outer) & 0xffffff)) }
        let actionTint = artwork.styleSource.map { theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.inner) & 0xffffff)) }
        let accent = walletClassicAccent
        return .record([
            "rev": .int(revision),
            "styled": .bool(artwork.styleSource != nil),
            "art": .string(gift && artwork.art != nil ? "walletHero:art:\(revision)" : ""),
            "model": .bool(gift && artwork.modelFile != nil),
            "tint": .string(WalletCollectibleHeroLoom.hex(tint ?? accent)),
            "actionTint": .string(WalletCollectibleHeroLoom.hex(actionTint ?? accent)),
            "pill": .string(WalletCollectibleHeroLoom.hex((tint ?? accent).withMultipliedBrightnessBy(0.8))),
            "photo": .string(!gift && image != nil ? "walletHero:photo:\(revision)" : ""),
            "lottie": .bool(!gift && lottie != nil),
            "lottieId": .string("walletHero.lottie:\(revision)"),
        ])
    }

    func source(_ update: @escaping (Value) -> Void) -> () -> Void {
        let disposable = artworkUpdates.get().start(next: update)
        return { disposable.dispose() }
    }

    func replay() {
        model?.replay()
    }

    func implement(_ libraries: LoomLibraries, decorate: @escaping (Value) -> Value) {
        libraries.implement("walletDetails.hero") { args in
            decorate(WalletCollectibleHeroLoom.layout(args))
        }
        libraries.implementSource("walletHero.artwork") { _, _, update in
            self.source(update)
        }
        libraries.implementAction("walletHero.replay") { _, _ in
            self.replay()
        }
    }

    var images: LoomImageSource {
        let pipeline = LoomImagePipeline()
        registerImages(in: pipeline)
        return pipeline
    }

    func registerImages(in pipeline: LoomImagePipeline) {
        pipeline.register("walletHero:") { [weak self] name, size, scale, deliver in
            guard let self else { deliver(nil, true); return nil }
            let parts = name.split(separator: ":")
            guard parts.count >= 3, Int(parts[2]) == self.revision else {
                deliver(nil, true)
                return nil
            }
            if parts[1] == "art" {
                deliver(self.artwork.art, true)
            } else if parts[1] == "backdrop" {
                let center = parts.count > 3 ? CGFloat(Double(parts[3]) ?? 88) : 88
                guard let source = self.artwork.styleSource, size.width > 0, size.height > 0 else {
                    deliver(nil, true)
                    return nil
                }
                let colors = UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { theme.contentFilter.apply(rgb: $0) }
                deliver(UniqueGiftBackgroundRenderer.makeImage(geometry: .header(size: size, patternCenterY: center), colors: colors, glyph: self.artwork.pattern.flatMap { UniqueGiftGlyph(image: $0)?.mask }, scale: scale), true)
            } else if parts[1] == "photo", let image = self.image {
                let arguments = TransformImageArguments(corners: ImageCorners(radius: 16), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsetsZero, scale: scale)
                let fetch = fetchedMediaResource(mediaBox: self.context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: image.resource)).start()
                let disposable = (self.environment.webFilePhoto(photo: image, scale: scale, useActualDimensions: true)
                |> deliverOnMainQueue).start(next: { data in
                    deliver(data.execute(arguments, data.data)?.generateImage(), data.data.fullSizeComplete)
                })
                return {
                    disposable.dispose()
                    fetch.dispose()
                }
            } else {
                deliver(nil, true)
            }
            return nil
        }
    }

    var layers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, element.style.image == "walletHero.model" else { return nil }
            let host = WalletCollectibleModelHost(account: self.context.account)
            host.set(self.artwork.modelFile.flatMap(walletDecodedMediaFile))
            self.model = host
            return host
        }
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self, element.style.image == "walletHero.lottie:\(self.revision)",
                  let content = self.content, let lottie = self.lottie else { return nil }
            return WalletCollectibleLottieControl(context: self.context, environment: self.environment, address: content.collectible.address, lottie: lottie)
        }
    }

    static func layout(_ args: [Value]) -> Value {
        guard args.count >= 2, case let .record(r) = args[0], let width = args[1].asDouble else { return .null }
        let gift = r["gift"]?.isTruthy ?? false
        let pill = r["pill"]?.isTruthy ?? false
        let glass = r["glass"]?.isTruthy ?? false
        let close = r["close"]?.isTruthy ?? false
        let multiline = r["multiline"]?.isTruthy ?? false
        let name = r["name"]?.text ?? ""
        let subtitle = (r["subtitle"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let description = gift ? "" : (r["description"]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let blockWidth = CGFloat(width) - 40
        let side = min(gift ? (pill ? 122 : 136) : 164, max(0, blockWidth - 64))
        let textWidth = max(0, blockWidth - 48)

        var head = name
        var tail = ""
        var bigTail = false
        if let range = name.range(of: "#[0-9]+$", options: .regularExpression) {
            head = String(name[..<range.lowerBound])
            tail = String(name[range])
            bigTail = gift && Int(name[range].dropFirst()) ?? 0 >= 1000
        }
        let title = NSMutableAttributedString(attributedString: walletCollectibleNameAttributedString(name, font: .medium(20)))
        if bigTail, let range = name.range(of: "#[0-9]+$", options: .regularExpression) {
            title.addAttribute(.font, value: NSFont.medium(15), range: NSRange(range, in: name))
        }
        let titleHeight = WalletDetailsLoomLibrary.measure(title, width: textWidth, lineLimit: 2, alignment: .center).size.height
        let subtitleFont: NSFont = pill ? (glass ? .normal(.short) : .medium(.short)) : .normal(.text)
        let subtitleTextHeight = subtitle.isEmpty ? nil : WalletDetailsLoomLibrary.measure(
            .initialize(string: subtitle, color: .black, font: subtitleFont), width: textWidth, lineLimit: multiline ? nil : 1, alignment: .center
        ).size.height
        let descriptionHeight = description.isEmpty ? nil : WalletDetailsLoomLibrary.measure(
            .initialize(string: description, color: .black, font: .normal(.text)), width: textWidth, alignment: .center
        ).size.height

        let scale = max(1, System.backingScale)
        func pixelFloor(_ v: CGFloat) -> CGFloat { floor(v * scale) / scale }
        let centerY: CGFloat = pill ? 83 : 88
        let mediaY: CGFloat = gift ? centerY - side / 2 : (close ? 56 : 0)
        let titleY: CGFloat = gift ? pixelFloor((pill ? 164 : 190) - titleHeight / 2) : mediaY + side + 18
        var textY = titleY + titleHeight
        var subtitleY: CGFloat = 0
        var subtitleHeight: CGFloat = 0
        if let subtitleTextHeight {
            subtitleHeight = subtitleTextHeight
            if pill {
                subtitleHeight = glass ? max(20, subtitleHeight + 4) : subtitleHeight + 6
            }
            subtitleY = textY + 6
            textY = subtitleY + subtitleHeight
        }
        let descriptionY = textY + 12
        var height: CGFloat
        if gift {
            height = pill ? max(222, 199 + (subtitleTextHeight ?? 0)) : (subtitleTextHeight == nil ? 220 : 248)
        } else {
            height = side + 18 + titleHeight
            if let subtitleTextHeight { height += 6 + subtitleTextHeight }
            if let descriptionHeight { height += 12 + descriptionHeight }
            if close { height += 56 }
        }
        var titleSpans: [Value] = [.record(["text": .string(head), "color": .string(gift ? "white" : "text")])]
        if !tail.isEmpty {
            var span: [String: Value] = ["text": .string(tail), "color": .string(gift ? "white@0.6" : "secondary")]
            if bigTail { span["size"] = .int(15) }
            titleSpans.append(.record(span))
        }
        return .record([
            "gift": .bool(gift), "pill": .bool(pill), "glass": .bool(glass), "multiline": .bool(multiline),
            "side": .double(Double(side)), "mediaY": .double(Double(mediaY)), "centerY": .double(Double(centerY)),
            "title": .list(titleSpans), "titleY": .double(Double(titleY)), "textWidth": .double(Double(textWidth)),
            "subtitle": .string(subtitle), "subtitleY": .double(Double(subtitleY)), "subtitleHeight": .double(Double(subtitleHeight)),
            "subtitleSize": .double(Double(pill ? 12 : 13)), "subtitleWeight": .string(pill && !glass ? "medium" : "regular"),
            "subtitleColor": .string(pill ? "white" : gift ? "white@0.6" : "secondary"), "subtitleTap": .bool(r["subtitleTap"]?.isTruthy ?? false),
            "description": .string(description), "descriptionY": .double(Double(descriptionY)),
            "height": .double(Double(height)),
        ])
    }
}

@available(macOS 10.15, *)
private final class WalletCollectibleModelHost: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private var file: TelegramMediaFile?
    private var sticker: InlineStickerItemLayer?
    private weak var view: NSView?
    private var size: CGSize = .zero

    init(account: Account) {
        self.account = account
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func set(_ file: TelegramMediaFile?) {
        guard file?.fileId != self.file?.fileId else { return }
        self.file = file
        rebuild()
    }

    func replay() {
        sticker?.playAgain()
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        self.size = size
        rebuild()
    }

    private func rebuild() {
        sticker?.removeFromSuperlayer()
        sticker = nil
        guard let file, size.width > 0 else { return }
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .onceEnd, ignorePreview: true)
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
    }
}

@available(macOS 10.15, *)
private final class WalletCollectibleLottieControl: Control, LoomNativeControl {
    private let disposable = DisposableSet()
    private let environment: WalletUIEnvironment
    private let address: String
    private var contents: Data?
    private var appliedSize: NSSize = .zero

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, address: String, lottie: TelegramMediaWebFile) {
        self.environment = environment
        self.address = address
        super.init(frame: .zero)
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        isHidden = true
        let mediaBox = context.account.postbox.mediaBox
        disposable.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: lottie.resource)).start())
        disposable.add((mediaBox.resourceData(lottie.resource, attemptSynchronously: true)
        |> filter { $0.complete }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self, data.size <= Int64(5 * 1024 * 1024), let fileData = data.read(), let contents = walletCollectibleLottieData(fileData) else { return }
            self.contents = contents
            self.apply()
        }))
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        disposable.dispose()
    }

    private func apply() {
        guard let contents, frame.width > 0, frame.size != appliedSize else { return }
        appliedSize = frame.size
        environment.setCollectibleAnimation(in: self, contents: contents, key: "wallet_collectible_hero_\(address)_\(contents.hashValue)", size: frame.size)
        isHidden = false
    }

    override func layout() {
        super.layout()
        apply()
    }

    var view: NSView { self }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
