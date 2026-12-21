import AppKit
import ChatCore
import FeatureNavigation
import InlineStickerLayer
import InputDataUI
import InputTextView
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils

final class ChatEmptyPeerOverlay {
    private enum Asset {
        case image(CGImage)
        case photo(TelegramMediaImage)
        case video(TelegramMediaFile)
    }

    private static let assetPrefix = "emptyPeerAsset:"
    private static let stickerPrefix = "emptyPeerSticker:"
    private static let imageQueue = Queue(name: "chat.empty-peer.image", qos: .userInitiated)

    private weak var item: ChatEmptyPeerItem?
    private var screen: LoomEmbeddedScreen?
    private let registry = LoomHostText(limit: 4, keepsTextForRegistration: true)
    private var images: [String: Asset] = [:]
    private var stickers: [String: () -> LoomHostedLayer] = [:]
    private var labels: [String: TelegramTextLayout] = [:]
    private var links: [String: (TelegramTextLayout, Any, NSRange)] = [:]
    private let linkHover = ChatTextLinkHover()
    private var generations: [String: (layout: TelegramTextLayout, palette: Int, spans: Value)] = [:]
    private var width = CGFloat.zero
    private var hasStand = false
    private var measuredWidth = CGFloat.zero
    private var themeIdentity: ObjectIdentifier?
    private let imageScope = UUID().uuidString

    init?(item: ChatEmptyPeerItem, frame: NSRect) {
        let context = item.chatInteraction.interactionContext
        let theme: LoomTheme = item.presentation.colors.isDark ? .dark : .light
        let environment = (context as? LoomUIContextProviding)?.loomUI ?? LoomUIEnvironment {
            LoomUIContext(theme: theme, localize: { $0 })
        }
        let images = LoomImagePipeline()
        images.register(Self.assetPrefix, baking: { [weak self] source, size, scale, _, deliver in
            self?.loadAsset(source, size: size, scale: scale, deliver: deliver)
        })
        guard let screen = LoomEmbeddedScreen(
            .bundled(id: "chat.history.empty-peer.presentation", bundle: .module),
            environment: environment, account: context as AnyObject, frame: frame, images: images,
            layers: { [weak self] element in self?.stickers[element.style.image]?() },
            prefetchImages: false, rendersInitially: false, hostTextRegistry: registry
        ) else { return nil }
        self.screen = screen
        screen.view.hostedLayerFilter = { $0.style.image.hasPrefix(Self.stickerPrefix) }
        screen.view.passesThroughUnpainted = true
        screen.onEvent = { [weak self] action, values in self?.perform(action, argument: values.first?.asString, active: values.last?.isTruthy == true) }
        update(item)
    }

    var mount: ChatHistoryEmptyOverlay? {
        guard let screen, let item else { return nil }
        return ChatHistoryEmptyOverlay(item, screen: screen, update: update)
    }

    private func update(_ item: ChatEmptyPeerItem) {
        guard let screen else { return }
        let view = screen.view
        let context = item.chatInteraction.interactionContext
        let theme = item.presentation
        let themeID = ObjectIdentifier(theme)
        if themeIdentity != themeID {
            themeIdentity = themeID
            screen.presentationOverride = theme
        }
        self.item = item
        typealias Metrics = ChatEmptyPeerItem.Metrics
        let size = view.bounds.size
        let stand = item.standImage
        let hasArt = stand != nil || item.managedBotColors != nil
        if width != size.width || hasStand != hasArt || measuredWidth == 0 {
            width = size.width
            hasStand = hasArt
            view.runtime.handle("measureWidth", [.double(width), .bool(hasStand), .record([
                "stand": .double(Metrics.textMeasureWidthWithStandImage),
                "margin": .double(Metrics.textMeasureWidthMargin), "maximum": .double(Metrics.textMeasureWidthDefault)
            ])])
            measuredWidth = max(1, view.runtime.value(of: "output")?.asDouble ?? 0)
        }

        images.removeAll(keepingCapacity: true)
        stickers.removeAll(keepingCapacity: true)
        labels.removeAll(keepingCapacity: true)
        links.removeAll(keepingCapacity: true)
        let body = item.measureText(width: measuredWidth)
        let bodyRecord = textRecord(body, id: "empty-peer-text", context: context, palette: view.theme.identity)
        let link = item.linkText.map { textRecord($0, id: "empty-peer-link", context: nil, palette: view.theme.identity) }
        let intro = item.introInfo.flatMap { introRecord($0, palette: view.theme.identity) }
        let media = item.image.flatMap { media -> Value? in
            let size = ChatLayoutUtils.contentSize(for: media, with: Metrics.mediaContentWidth)
            if let photo = media as? TelegramMediaImage {
                return assetRecord(.photo(photo), key: "photo:\(photo.imageId):\(photo.representations.last?.resource.id.stringRepresentation ?? ""):\(size)", size: size)
            }
            if let file = media as? TelegramMediaFile {
                return assetRecord(.video(file), key: "video:\(file.fileId):\(file.resource.id.stringRepresentation):\(size)", size: size)
            }
            return nil
        }
        let art = item.managedBotColors.map { colors in
            func icon(_ name: TelegramThemeImage) -> Value {
                let icon = TelegramThemeHooks.shared.image(name)
                guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .null }
                return assetRecord(.image(image), key: name.rawValue, size: icon.size)
            }
            return dimensions(Metrics.managedBotPreview, [
                "colors": .list([.string(colors.top.darker().loomSRGBHex), .string(colors.bottom.darker().loomSRGBHex)]),
                "pattern": icon(.iconManageBotPattern), "code": icon(.iconManageBotCode)
            ])
        } ?? stand.map { image, side in
            let size = CGSize(width: side, height: image.backingSize.aspectFitted(CGSize(width: side, height: side)).height)
            return assetRecord(.image(image), key: "art:\(ObjectIdentifier(image))", size: size)
        }
        let sticker = item.sticker.map { file -> Value in
            let target = CGSize(width: Metrics.stickerSide, height: Metrics.stickerSide)
            let size = file.dimensions?.size.aspectFitted(target) ?? target
            let token = Self.stickerPrefix + "greeting:\(context.account.id):\(file.fileId)"
            stickers[token] = {
                EmptyPeerStickerLayer(InlineStickerItemLayer(account: context.account, file: file, size: size), context: context)
            }
            return dimensions(size, ["source": .string(token)])
        }
        view.publish("card", .record([
            "w": .double(size.width), "h": .double(size.height), "scale": .double(System.backingScale),
            "body": bodyRecord,
            "link": link ?? .null, "intro": intro ?? .null, "premium": .bool(item.premiumRequired),
            "media": media ?? .null, "stand": art ?? .null, "sticker": sticker ?? .null,
            "padding": .double(Metrics.containerPadding), "minimumWidth": .double(Metrics.containerMinWidth),
            "bottom": .double(item.bottomObstruction), "obstructionGap": .double(ChatEmptyPeerItem.obstructionGap),
            "vertical": .bool(item.chatInteraction.presentation.monoforumState == .vertical),
            "verticalOffset": .double(Metrics.monoforumXOffset),
            "assistant": .bool(item.chatInteraction.assistantLayout),
            "background": .string(theme.colors.background.loomSRGBHex), "accent": .string(theme.colors.accent.loomSRGBHex)
        ]))
    }

    private func dimensions(_ size: CGSize, _ payload: [String: Value]) -> Value {
        .record(payload.merging(["w": .double(size.width), "h": .double(size.height)]) { current, _ in current })
    }

    private func textRecord(_ label: TelegramTextLayout, id: String, context: (any AccountContextProtocol)?, palette: Int) -> Value {
        labels[id] = label
        var ranges: [(range: NSRange, target: String)] = []
        var hoverRegions: [Value] = []
        for (range, value) in label.value.linkRuns {
            let token = id + "#\(ranges.count)"
            ranges.append((range, token))
            links[token] = (label, value, range)
            if label.interactions.longHoverOnLink != nil {
                hoverRegions += label.rects(of: range).enumerated().map { index, rect in
                    dimensions(rect.size, [
                        "token": .string(token), "id": .string(token + ".\(index)"),
                        "x": .double(rect.minX), "y": .double(rect.minY)
                    ])
                }
            }
        }
        var emoji: [Value] = []
        if let context {
            let textColor = label.lastInk ?? theme.colors.text
            for embedded in label.embeddedItems where embedded.rect.width > 10 {
                guard let sticker = embedded.value as? InlineStickerItem, case let .attribute(attribute) = sticker.source else { continue }
                let token = Self.stickerPrefix + "\(id):\(emoji.count):\(attribute.fileId):\((attribute.color ?? textColor).argb)"
                stickers[token] = {
                    EmptyPeerStickerLayer(InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                                               emoji: attribute, size: embedded.rect.size, playPolicy: sticker.playPolicy ?? .loop,
                                                               textColor: textColor), context: context)
                }
                emoji.append(dimensions(embedded.rect.size, [
                    "source": .string(token), "x": .double(embedded.rect.minX), "y": .double(embedded.rect.minY)
                ]))
            }
        }
        let spans: Value
        if let entry = generations[id], entry.layout === label && entry.palette == palette {
            spans = entry.spans
        } else if let host = ChatPlainLabel.hostLayout(label) {
            let generation = registry.register(id, host.withLinks(ranges, paletteIdentity: palette))
            spans = LoomHostText.spans(id: id, generation: generation, text: label.value.string)
            generations[id] = (label, palette, spans)
        } else {
            spans = .list([])
        }
        return dimensions(label.layoutSize, [
            "id": .string(id), "spans": spans, "lines": .int(label.lineCount), "emoji": .list(emoji),
            "spoken": .string(String.spokenLabel(label.value.spoken)), "hover": .list(hoverRegions),
            "mayMenu": .bool(label.mayItems && !label.alwaysStaticItems)
        ])
    }

    private func introRecord(_ label: TelegramTextLayout, palette: Int) -> Value? {
        guard let lines = ChatEmptyPeerItem.introLineFacts(label) else { return nil }
        return .record([
            "label": textRecord(label, id: "empty-peer-intro-text", context: nil, palette: palette),
            "lines": lines
        ])
    }

    private func assetRecord(_ asset: Asset, key: String, size: CGSize) -> Value {
        let source = Self.assetPrefix + imageScope + ":" + key
        images[source] = asset
        return dimensions(size, ["source": .string(source)])
    }

    private func loadAsset(_ source: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let asset = images[source], let context = item?.chatInteraction.interactionContext else { return nil }
        let signal: Signal<ImageDataTransformation, NoError>
        let dimensions: CGSize
        switch asset {
        case let .image(image):
            deliver(image, true)
            return nil
        case let .photo(photo):
            signal = chatMessagePhoto(account: context.account, imageReference: .standalone(media: photo), scale: scale, autoFetchFullSize: true)
            dimensions = photo.representationForDisplayAtSize(PixelDimensions(size))?.dimensions.size ?? size
        case let .video(video):
            signal = chatMessageVideo(account: context.account, fileReference: .standalone(media: video), scale: scale)
            dimensions = video.dimensions?.size ?? size
        }
        let corners = LoomImageOptions(topLeft: 20, topRight: 20, bottomLeft: 0, bottomRight: 0)
        let arguments = TransformImageArguments(corners: corners, imageSize: dimensions.aspectFitted(size), boundingSize: size, resizeMode: .blurBackground, scale: scale)
        let queue = Self.imageQueue
        let subscription = (signal |> deliverOn(queue)).start(next: { data in
            let render = {
                guard let drawing = data.execute(arguments, data.data) else {
                    if data.data.fullSizeComplete { deliver(nil, true) }
                    return
                }
                deliver(drawing.displayImage(content: true), data.data.fullSizeComplete)
            }
            if let prepare = data.prepare { prepare(arguments, data.data) { queue.async(render) } }
            else { render() }
        })
        return { subscription.dispose() }
    }

    private func perform(_ action: String, argument: String?, active: Bool) {
        guard let item, let view = screen?.view else { return }
        switch action {
        case "sendSticker":
            item.sendSticker()
        case "premium":
            guard let id = argument else { return }
            let context = item.chatInteraction.interactionContext
            let source: FeaturePremiumBoardingPrompt = id == "empty-peer-intro" ? .businessIntro : .settings
            AppActions.perform(.featureShowPremiumBoardingPromptFromRegion, context, (context.window, source, false, nil, { [weak view] in
                guard let view, let element = view.element(id: id) else { return nil }
                return ModalMorphRegion(view: view, rect: view.rect(of: element))
            }))
        case "hoverLink":
            guard active, let argument, let (label, target, range) = links[argument] else {
                linkHover.cancel()
                return
            }
            linkHover.begin(link: target, range: range, in: label, over: view, isCurrent: { [weak self, weak label, weak view] in
                view?.window != nil && self?.links[argument]?.0 === label
            })
        case "openLink":
            guard let argument, let (label, target, range) = links[argument] else { return }
            let id = argument.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            if let element = view.element(id: id), let window = view.window,
               let relative = ChatTextLinkGeometry.frame(of: range, lines: label.drawnLines, origins: label.drawnOrigins, lineHeight: label.drawnLineHeight) {
                let origin = view.rect(of: element).origin
                let frame = relative.offsetBy(dx: origin.x, dy: origin.y)
                if let image = LoomModalMorph.controlImage(view, rect: frame) {
                    LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(frame, to: nil)))
                }
            }
            label.interactions.processURL(target)
        case "labelMenu":
            guard let argument, let label = labels[argument], let event = Platform.current.input.nativeEvent, let element = view.element(id: argument) else { return }
            let origin = view.rect(of: element).origin
            let point = view.convert(event.locationInWindow, from: nil).offsetBy(dx: -origin.x, dy: -origin.y)
            let link = label.link(at: point)
            label.selectWord(at: point)
            let range = label.selectedRange.range
            let selected = range.location != NSNotFound && NSMaxRange(range) <= label.value.length ? range : nil
            let interactions = label.interactions
            let address = link.flatMap { interactions.resolveLink($0.0) }
            let translation = address == nil ? (view.window as? Window).flatMap { window in
                interactions.translate?(selected.flatMap { label.value.substring($0) } ?? label.value.string, window)
            } : nil
            let rows = ChatEmptyPeerPresentation.resolve("labelMenuItems", [
                "copy": link.map { .string(interactions.localizeLinkCopy($0.1)) } ?? .null,
                "translate": translation.map { .string($0.title) } ?? .null,
                "translateEnabled": .bool(translation?.isEnabled == true)
            ]) ?? .null
            let context = LoomAppMenuHooks.context?(item.presentation)
                ?? LoomUIContext(theme: view.theme, localize: { translate(key: $0, []) })
            view.showMenu(LoomMenuItem.parse(rows), context: context, media: LoomAppMenuHooks.media,
                          hasIcon: LoomAppMenuHooks.hasIcon, event: event) { action in
                switch action.reply.asString {
                case "copy":
                    if let address {
                        LoomView.copyPlainText(address)
                    } else if interactions.copy?() != true, let selected, !interactions.copyValue(label.value, selected), let text = label.value.substring(selected) {
                        LoomView.copyPlainText(text)
                    }
                case "translate":
                    translation?.handler?()
                default:
                    break
                }
            }
        default:
            break
        }
    }
}

private final class EmptyPeerStickerLayer: LoomHostedLayer {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?

    init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
        self.sticker = sticker
        self.context = context
        sticker.isPlayable = false
    }

    deinit { sticker.isPlayable = false }

    var layer: CALayer { sticker }
    var playsMedia: Bool { true }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}

    func setPlayable(_ value: Bool) {
        let playable = value && context?.isLite(.emoji) == false && sticker.superview?.window?.isKeyWindow == true
        sticker.isPlayable = playable
        if playable { sticker.resumeIfNeeded() }
    }
}
