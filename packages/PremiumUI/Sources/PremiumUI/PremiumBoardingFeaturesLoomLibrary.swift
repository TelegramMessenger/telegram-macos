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

    static let order: [PremiumValue] = [.stories, .business, .double_limits, .more_upload, .faster_download, .voice_to_text, .no_ads, .infinite_reactions, .emoji_status, .premium_stickers, .animated_emoji, .advanced_chat_management, .profile_badge, .animated_userpics, .translations, .peer_colors, .wallpapers, .saved_tags, .last_seen, .message_privacy, .pm_noforwards, .folder_tags, .business_location, .business_hours, .quick_replies, .greeting_message, .away_message, .business_bots, .business_intro, .business_links, .todo, .ai_compose, .rich_formatting]

    static func make(context: any AccountContextProtocol, presentation: TelegramPresentationTheme, value: PremiumValue, stickers: [TelegramMediaFile], configuration: PremiumPromoConfiguration, size: NSSize, back: @escaping () -> Void, accept: PremiumFeaturesAccept?) -> Screen {
        let session = PremiumBoardingFeaturesSession(context: context, presentation: presentation, stickers: stickers, configuration: configuration, accept: accept)
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumFeatures])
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
        var slides: [String: Value] = [:]
        for item in order {
            slides[item.rawValue] = .record(["title": .string(item.title(context.premiumLimits)), "info": .string(item.info(context.premiumLimits))])
        }
        return .record([
            "width": .int(Int(size.width)),
            "height": .int(Int(size.height)),
            "initial": .string(value.rawValue),
            "accept": .int(Int(accept?.height ?? 0)),
            "acceptTitle": .string(accept?.title ?? ""),
            "acceptEnabled": .bool(accept?.enabled ?? true),
            "acceptShimmer": .bool(accept?.kind != .ok),
            "demo": demo(area: NSMakeSize(CGFloat(Int(size.width)), CGFloat(Int(size.height)) - 174)),
            "text": .string(hex(presentation.colors.text)),
            "background": .string(hex(presentation.colors.background)),
            "dots": .string(hex(presentation.colors.grayIcon.withAlphaComponent(0.8))),
            "slides": .record(slides),
            "limits": .list(limits(context.premiumLimits)),
            "extras": .record([
                "stories": .list(extras(PremiumBoardingExtraFeatureItem.stories)),
                "business": .list(extras(PremiumBoardingExtraFeatureItem.business)),
            ]),
            "surface": .string(hex(presentation.colors.grayForeground)),
            "gray": .string(hex(presentation.colors.grayText)),
            "border": .string(hex(presentation.colors.border)),
        ])
    }

    static func demo(area: NSSize) -> Value {
        let phone = PremiumDemoPhone.size
        func rect(_ position: PremiumDemoPosition) -> Value {
            let geometry = PremiumDemoGeometry(area: area, phone: phone, position: position)
            return .record([
                "px": .double(Double(geometry.phone.minX)),
                "py": .double(Double(geometry.phone.minY)),
                "pw": .double(Double(geometry.phone.width)),
                "ph": .double(Double(geometry.phone.height)),
            ])
        }
        return .record(["top": rect(.top), "bottom": rect(.bottom)])
    }

    static func limits(_ limits: PremiumLimitConfig) -> [Value] {
        return PremiumBoardingDoubleItem.all.map { item in
            let info = item.info(limits)
            return .record([
                "title": .string(item.title(limits)),
                "info": .string(info),
                "infoSpans": limitInfoSpans(info),
                "free": .string(item.defaultLimit(limits)),
                "premium": .string(item.premiumLimit(limits)),
                "color": .string(hex(item.color)),
            ])
        }
    }

    private static func limitInfoSpans(_ info: String) -> Value {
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

    static func extras(_ items: [PremiumBoardingExtraFeatureItem]) -> [Value] {
        return items.map { item in
            .record([
                "title": .string(item.title),
                "info": .string(item.info),
                "icon": .string("premium-features:extra:\(item.key)"),
            ])
        }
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
            if name.hasPrefix("premium-features:extra:"), let item = PremiumBoardingExtraFeatureItem.all.first(where: { "premium-features:extra:\($0.key)" == name }) {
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
    public enum Kind {
        case subscribe
        case ok
    }

    public let title: String
    public let enabled: Bool
    public let kind: Kind
    public let height: CGFloat
    public let perform: (Window?) -> Void

    public init(title: String, enabled: Bool, kind: Kind, height: CGFloat = 40, perform: @escaping (Window?) -> Void) {
        self.title = title
        self.enabled = enabled
        self.kind = kind
        self.height = height
        self.perform = perform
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
