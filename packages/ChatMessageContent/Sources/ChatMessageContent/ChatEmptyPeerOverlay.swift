import Foundation
import ChatCore
import FeatureNavigation
import InlineText
import InlineStickers
import LottiePlayer
import TelegramUtils
import InputDataUI
import InputTextView
import Localization
import LoomApp
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import PlatformServices; import Colors; import FoundationUtils

final class ChatEmptyPeerOverlay {
    private enum Asset {
        case image(LoomPixelImage)
        case photo(TelegramMediaImage)
        case video(TelegramMediaFile)
    }

    private static let imageQueue = Queue(name: "chat.empty-peer.image", qos: .userInitiated)

    private unowned let item: ChatEmptyPeerItem
    private let context: any AccountContextProtocol
    let pipeline = LoomImagePipeline()
    private let registry = LoomHostText.shared
    private var images: [String: Asset] = [:]
    private var frames: [FrameSourceDescriptor: FrameSourceRegistration] = [:]
    private var usedFrames: Set<FrameSourceDescriptor> = []
    private var labels: [String: TelegramTextLayout] = [:]
    private var links: [String: (TelegramTextLayout, Any, NSRange)] = [:]
    private let linkHover = ChatTextLinkHover()
    private var generations: [String: (layout: TelegramTextLayout, palette: Int, spans: Value)] = [:]
    private var width = CGFloat.zero
    private var hasStand = false
    private var measuredWidth = CGFloat.zero
    private let imageScope = UUID().uuidString

    init(_ item: ChatEmptyPeerItem) {
        self.item = item
        context = item.chatInteraction.interactionContext
        pipeline.register(ChatEmptyPeerItem.assetPrefix, baking: { [weak self] source, size, scale, _, deliver in
            self?.loadAsset(source, size: size, scale: scale, deliver: deliver)
        })
    }

    deinit { generations.keys.forEach { registry.unregister(imageScope + $0) } }

    private func frame(_ id: Int64, file: TelegramMediaFile?, tint: PlatformColor? = nil) -> String? {
        let key = EmojiFrames.descriptor(fileId: id, file: file, tintable: tint == nil ? nil : true)
        usedFrames.insert(key)
        if frames[key] == nil {
            frames[key] = EmojiFrames.register(fileId: id, file: file, context: context, explicitColor: tint,
                resolveFile: { [weak context] id in context?.inlinePacksContext.load(fileId: id) ?? .single(nil) })?.registration
        }
        return frames[key]?.key
    }

    func facts(width viewWidth: CGFloat, view: any LoomPageView) -> Value {
        let theme = item.presentation
        typealias Metrics = ChatEmptyPeerItem.Metrics
        let stand = item.standImage
        let hasArt = stand != nil || item.managedBotColors != nil
        if width != viewWidth || hasStand != hasArt || measuredWidth == 0 {
            width = viewWidth
            hasStand = hasArt
            measuredWidth = max(1, ChatEmptyPeerPresentation.resolve("measureWidth", ["width": .double(width), "art": .bool(hasStand)])?.asDouble ?? 0)
        }

        usedFrames.removeAll(keepingCapacity: true)
        images.removeAll(keepingCapacity: true)
        labels.removeAll(keepingCapacity: true)
        links.removeAll(keepingCapacity: true)
        let body = item.measureText(width: measuredWidth)
        let bodyRecord = textRecord(body, id: "empty-peer-text", context: context, palette: view.theme.identity)
        let link = item.linkText.map { textRecord($0, id: "empty-peer-link", context: nil, palette: view.theme.identity) } ?? .null
        let intro = item.introInfo.flatMap { introRecord($0, palette: view.theme.identity) } ?? .null
        let media = item.image.flatMap { media -> Value? in
            switch media {
            case let .image(photo):
                let size = ChatLayoutUtils.contentSize(for: photo, with: Metrics.mediaContentWidth)
                return assetRecord(.photo(photo), key: "photo:\(photo.imageId):\(photo.representations.last?.resource.id.stringRepresentation ?? ""):\(size)", size: size)
            case let .file(file):
                let size = ChatLayoutUtils.contentSize(for: file, with: Metrics.mediaContentWidth)
                return assetRecord(.video(file), key: "video:\(file.fileId):\(file.resource.id.stringRepresentation):\(size)", size: size)
            default:
                return nil
            }
        } ?? .null
        let art = item.managedBotColors.map { colors in
            func icon(_ name: TelegramThemeImage) -> Value {
                let icon = themeImage(name)
                guard let image = icon.cgImage else { return .null }
                return assetRecord(.image(image), key: name.rawValue, size: icon.size)
            }
            return dimensions(Metrics.managedBotPreview, [
                "colors": .list([.string(colors.top.darker().loomSRGBHex), .string(colors.bottom.darker().loomSRGBHex)]),
                "pattern": icon(.iconManageBotPattern), "code": icon(.iconManageBotCode)
            ])
        } ?? stand.map { image, side in
            let size = CGSize(width: side, height: image.backingSize.aspectFitted(CGSize(width: side, height: side)).height)
            return assetRecord(.image(image), key: "art:\(ObjectIdentifier(image))", size: size)
        } ?? .null
        let sticker = item.sticker.flatMap { file -> Value? in
            guard let key = frame(file.fileId.id, file: file) else { return nil }
            let target = CGSize(width: Metrics.stickerSide, height: Metrics.stickerSide)
            return dimensions(file.dimensions?.size.aspectFitted(target) ?? target, [
                "key": .string(key), "still": .bool(context.isLite(.emoji) || context.isLite(.stickers) || EmojiFrames.kind(for: file) == .stillImage)
            ])
        } ?? .null
        frames = frames.filter { usedFrames.contains($0.key) }
        return .record([
            "scale": .double(System.backingScale),
            "body": bodyRecord,
            "link": link, "intro": intro, "premium": .bool(item.premiumRequired),
            "media": media, "stand": art, "sticker": sticker,
            "vertical": .bool(item.chatInteraction.presentation.monoforumState == .vertical),
            "assistant": .bool(item.chatInteraction.assistantLayout),
            "background": .string(theme.colors.background.loomSRGBHex), "accent": .string(theme.colors.accent.loomSRGBHex)
        ])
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
            let still = context.isLite(.emoji) || Platform.current.accessibility.reduceMotion
            let textColor = label.lastInk ?? theme.colors.text
            for embedded in label.embeddedItems where embedded.rect.width > 10 {
                guard let sticker = embedded.value as? InlineStickerItem, case let .attribute(attribute) = sticker.source else { continue }
                guard let key = frame(attribute.fileId, file: attribute.file, tint: attribute.color) else { continue }
                let rect = EmojiFrames.fitRect(for: attribute.file, in: embedded.rect)
                let color = EmojiFrames.tintColor(for: attribute.file, textColor: textColor, explicit: attribute.color)
                emoji.append(dimensions(rect.size, [
                    "k": .string(key), "m": .string((sticker.playPolicy ?? .loop).frameMode(still: still)),
                    "c": color.map { .string($0.loomSRGBHex) } ?? .null, "x": .double(rect.minX), "y": .double(rect.minY)
                ]))
            }
        }
        let spans: Value
        if let entry = generations[id], entry.layout === label && entry.palette == palette {
            spans = entry.spans
        } else if let host = ChatPlainLabel.hostLayout(label) {
            let generation = registry.register(imageScope + id, host.withLinks(ranges, paletteIdentity: palette))
            spans = LoomHostText.spans(id: imageScope + id, generation: generation, text: label.value.string)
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
        guard let lines = ChatEmptyPeerItem.introLineFacts(label),
              let shape = ChatEmptyPeerItem.connectedPill(lines: lines, width: label.layoutSize.width) else { return nil }
        return .record([
            "label": textRecord(label, id: "empty-peer-intro-text", context: nil, palette: palette),
            "shape": .record(shape)
        ])
    }

    private func assetRecord(_ asset: Asset, key: String, size: CGSize) -> Value {
        let source = ChatEmptyPeerItem.assetPrefix + imageScope + ":" + key
        images[source] = asset
        return dimensions(size, ["source": .string(source)])
    }

    private func loadAsset(_ source: String, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let asset = images[source] else { return nil }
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

    func perform(_ action: String, _ arguments: [Value], over view: any LoomPageView) -> Bool {
        let argument = arguments.first?.asString
        switch action {
        case "emptySticker":
            item.sendSticker()
        case "emptyPremium":
            guard let id = argument else { break }
            let context = item.chatInteraction.interactionContext
            context.showPremium(id == "empty-peer-intro" ? .business_intro : .settings, from: .region { [weak view] in
                guard let view, let rect = view.pageRect(id: id) else { return nil }
                return ModalMorphRegion(view: view, rect: rect)
            })
        case "emptyLinkHover":
            guard arguments.last?.isTruthy == true, let argument, let (label, target, range) = links[argument] else {
                linkHover.cancel()
                break
            }
            linkHover.begin(link: target, range: range, in: label, over: view, isCurrent: { [weak self, weak label, weak view] in
                view?.window != nil && self?.links[argument]?.0 === label
            })
        case "emptyLink":
            guard let argument, let (label, target, range) = links[argument] else { break }
            let id = argument.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            if let origin = view.pageRect(id: id)?.origin, let window = view.window,
               let relative = ChatTextLinkGeometry.frame(of: range, lines: label.drawnLines, origins: label.drawnOrigins, lineHeight: label.drawnLineHeight) {
                let frame = relative.offsetBy(dx: origin.x, dy: origin.y)
                if let image = LoomModalMorph.controlImage(view, rect: frame) {
                    LoomModalMorphContext.register(image: image, screenRect: window.convertToScreen(view.convert(frame, to: nil)))
                }
            }
            label.interactions.processURL(target)
        case "emptyMenu":
            guard let argument, let label = labels[argument], let event = Platform.current.input.currentEvent, let origin = view.pageRect(id: argument)?.origin else { break }
            let point = view.convert(event.locationInWindow, from: nil).offsetBy(dx: -origin.x, dy: -origin.y)
            let link = label.link(at: point)
            label.selectWord(at: point)
            let range = label.selectedRange.range
            let selected = range.location != NSNotFound && NSMaxRange(range) <= label.value.length ? range : nil
            let interactions = label.interactions
            let address = link.flatMap { interactions.resolveLink($0.0) }
            let translation = address == nil ? view.handlerWindow.flatMap { window in
                interactions.translate?(selected.flatMap { label.value.substring($0) } ?? label.value.string, window)
            } : nil
            let copy = link.map { Value.string(interactions.localizeLinkCopy($0.1)) } ?? .null, translateTitle = translation.map { Value.string($0.title) } ?? .null
            let rows = ChatEmptyPeerPresentation.resolve("labelMenuItems", ["copy": copy, "translate": translateTitle, "translateEnabled": .bool(translation?.isEnabled == true)]) ?? .null
            let context = LoomAppMenuHooks.context?(item.presentation)
                ?? LoomUIContext(theme: view.theme, localize: { translate(key: $0, []) })
            view.showMenu(LoomMenuItem.parse(rows), context: context, media: LoomAppMenuHooks.media,
                          hasIcon: LoomAppMenuHooks.hasIcon, event: event) { action in
                switch action.reply.asString {
                case "copy":
                    if let address {
                        LoomPlatformView.copyPlainText(address)
                    } else if interactions.copy?() != true, let selected, !interactions.copyValue(label.value, selected), let text = label.value.substring(selected) {
                        LoomPlatformView.copyPlainText(text)
                    }
                case "translate":
                    translation?.handler?()
                default:
                    break
                }
            }
        default:
            return false
        }
        return true
    }
}
