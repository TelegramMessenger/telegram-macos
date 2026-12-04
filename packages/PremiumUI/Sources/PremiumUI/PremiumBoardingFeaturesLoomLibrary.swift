import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PremiumBoardingFeaturesLoomLibrary {
    struct Screen {
        let libraries: LoomLibraries
        let images: LoomImageSource
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let state: [String: Value]
    }

    static func make(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, value: PremiumValue, stickers: [TelegramMediaFile], configuration: PremiumPromoConfiguration, size: NSSize, back: @escaping () -> Void, accept: PremiumFeaturesAccept?) -> Screen {
        let session = PremiumBoardingFeaturesSession(context: context, presentation: presentation, stickers: stickers, configuration: configuration, accept: accept)
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumFeatures])
        libraries.implement("premiumFeatures.limitInfoSpans") { args in
            PremiumBoardingFeaturesLoomLibrary.limitInfoSpans(args.first?.asString ?? "")
        }
        libraries.implementAction("premiumFeatures.back") { _, _ in
            back()
        }
        libraries.implementAction("premiumFeatures.accept") { _, call in
            session.performAccept(window: (call.origin as? NSView)?.window as? Window)
        }
        let images = PremiumBoardingFeaturesImages(session: session, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let state: [String: Value] = ["data": record(context: context, presentation: presentation, value: value, size: size, accept: accept)]
        return Screen(libraries: libraries, images: images, media: { element, _ in session.media(element) }, layers: { element in session.hostedLayer(element) }, state: state)
    }

    static func record(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, value: PremiumValue, size: NSSize, accept: PremiumFeaturesAccept?) -> Value {
        let width = Int(size.width)
        let height = Int(size.height)
        let phone = PremiumDemoPhone.size
        let phoneFrame = PremiumDemoGeometry(area: NSSize(width: CGFloat(width), height: CGFloat(height) - 174), phone: phone, position: .top).phone
        let limits = context.premiumLimits
        return .record([
            "width": .int(width),
            "height": .int(height),
            "initial": .string(value.rawValue),
            "accept": accept?.record ?? .null,
            "phone": .record([
                "width": .double(Double(phone.width)),
                "height": .double(Double(phone.height)),
                "x": .double(Double(phoneFrame.minX)),
            ]),
            "text": .string(hex(presentation.colors.text)),
            "background": .string(hex(presentation.colors.background)),
            "dots": .string(hex(presentation.colors.grayIcon.withAlphaComponent(0.8))),
            "limits": .record([
                "channels": .int(limits.channels_limit_premium),
                "pins": .int(limits.dialog_pinned_limit_premium),
                "publicLinks": .int(limits.channels_public_limit_premium),
                "savedGifs": .int(limits.saved_gifs_limit_premium),
                "favoriteStickers": .int(limits.stickers_faved_limit_premium),
                "bio": .int(limits.about_length_limit_premium),
                "captions": .int(limits.caption_length_limit_premium),
                "folders": .int(limits.dialog_filters_limit_premium),
                "chatsInFolder": .int(limits.dialog_filters_chats_limit_premium),
                "uploadBytes": .int(limits.upload_max_fileparts_default),
            ]),
            "free": .record([
                "channels": .int(limits.channels_limit_default),
                "pins": .int(limits.dialog_pinned_limit_default),
                "publicLinks": .int(limits.channels_public_limit_default),
                "savedGifs": .int(limits.saved_gifs_limit_default),
                "favoriteStickers": .int(limits.stickers_faved_limit_default),
                "bio": .int(limits.about_length_limit_default),
                "captions": .int(limits.caption_length_limit_default),
                "folders": .int(limits.dialog_filters_limit_default),
                "chatsInFolder": .int(limits.dialog_filters_chats_limit_default),
                "accounts": .int(normalAccountsLimit),
            ]),
            "limitColors": .record(Dictionary(uniqueKeysWithValues: PremiumBoardingDoubleItem.all.map { item in
                (String(describing: item), .string(hex(item.color)))
            })),
            "surface": .string(hex(presentation.colors.grayForeground)),
            "gray": .string(hex(presentation.colors.grayText)),
            "border": .string(hex(presentation.colors.border)),
        ])
    }

    static func limitInfoSpans(_ info: String) -> Value {
        let attributed = NSMutableAttributedString(string: info)
        LinkHooks.shared.detectLinks(attributed, [.Links])
        let string = info as NSString
        var spans: [Value] = []
        var hasColor = false
        attributed.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            var span: [String: Value] = ["text": .string(string.substring(with: range))]
            if let color = value as? NSColor {
                span["color"] = .string(hex(color))
                hasColor = true
            }
            spans.append(.record(span))
        }
        return hasColor ? .list(spans) : .null
    }

    static func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        let parts = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
        return "#" + parts.map { String(format: "%02x", max(0, min(255, $0))) }.joined()
    }
}

final class PremiumBoardingFeaturesSession {
    let context: any AccountContextProtocol
    let presentation: TelegramPresentationTheme
    let stickers: [TelegramMediaFile]
    let configuration: PremiumPromoConfiguration
    let accept: PremiumFeaturesAccept?

    init(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, stickers: [TelegramMediaFile], configuration: PremiumPromoConfiguration, accept: PremiumFeaturesAccept?) {
        self.context = context
        self.presentation = presentation
        self.stickers = stickers
        self.configuration = configuration
        self.accept = accept
    }

    func image(_ name: String) -> CGImage? {
        switch name {
        case "premium-features:back:gray":
            return TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(presentation.colors.grayIcon)
        case "premium-features:back:white":
            return TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(.white)
        case "premium-features:phone":
            return PremiumDemoPhone.image
        default:
            let prefix = "premium-features:extra:"
            if name.hasPrefix(prefix), let item = PremiumBoardingExtraFeatureItem(rawValue: String(name.dropFirst(prefix.count))) {
                return item.image
            }
            return nil
        }
    }

    func performAccept(window: Window?) {
        guard let accept, accept.enabled else {
            return
        }
        accept.perform(window)
    }

    private var carouselStickers: [TelegramMediaFile] {
        Array(stickers.prefix(15))
    }

    func media(_ element: Element) -> LoomNativeControl? {
        guard element.kind == .media else { return nil }
        if element.style.image == "premiumFeatures:carouselEffects" {
            return StickersCarouselEffectsControl(context: context, stickers: carouselStickers)
        }
        let parts = element.style.image.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6, parts[0] == "premiumFeatures", parts[1] == "slide", parts[3] == "video", let value = PremiumValue(rawValue: parts[2]) else { return nil }
        let slide = PremiumFeatureSlideView(position: parts[5] == "bottom" ? .bottom : .top, decoration: parts[4], phone: PremiumDemoPhone.size)
        slide.setup(context: context, video: configuration.videos[value.rawValue])
        return PremiumFeatureNativeControl(slide)
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        guard element.kind == .media, element.style.image == "premiumFeatures:carousel" else { return nil }
        return StickersCarouselLayer(account: context.account, stickers: carouselStickers)
    }
}

public struct PremiumFeaturesAccept {
    public enum Kind: String {
        case subscribe
        case ok
    }

    struct Offer {
        let months: Int
        let fullAmount: String
        let renewal: Bool
        let canPay: Bool
        let activateForFree: Bool
    }

    public let title: String
    public let enabled: Bool
    public let kind: Kind
    public let height: CGFloat
    public let perform: (Window?) -> Void
    private let label: [String: Value]

    public init(title: String, enabled: Bool, kind: Kind, height: CGFloat = 40, perform: @escaping (Window?) -> Void) {
        self.init(title: title, enabled: enabled, kind: kind, height: height,
                  label: ["title": .string(title), "enabled": .bool(enabled)], perform: perform)
    }

    init(offer: Offer, perform: @escaping (Window?) -> Void) {
        self.init(title: "", enabled: offer.canPay || offer.activateForFree, kind: .subscribe, height: 40, label: [
            "offer": .record([
                "months": .int(offer.months),
                "fullAmount": .string(offer.fullAmount),
                "renewal": .bool(offer.renewal),
                "canPay": .bool(offer.canPay),
                "activateForFree": .bool(offer.activateForFree),
            ]),
        ], perform: perform)
    }

    init(perform: @escaping (Window?) -> Void) {
        self.init(title: "", enabled: true, kind: .ok, height: 40, label: [:], perform: perform)
    }

    private init(title: String, enabled: Bool, kind: Kind, height: CGFloat, label: [String: Value], perform: @escaping (Window?) -> Void) {
        self.title = title
        self.enabled = enabled
        self.kind = kind
        self.height = height
        self.label = label
        self.perform = perform
    }

    var record: Value {
        var fields = label
        fields["height"] = .int(Int(height))
        fields["kind"] = .string(kind.rawValue)
        return .record(fields)
    }
}

private final class PremiumBoardingFeaturesImages: LoomImageSource {
    private weak var session: PremiumBoardingFeaturesSession?
    private let fallback: LoomImageSource?

    init(session: PremiumBoardingFeaturesSession, fallback: LoomImageSource?) {
        self.session = session
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix("premium-features:")
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(session?.image(name), false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(session?.image(name), false)
            return nil
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}
