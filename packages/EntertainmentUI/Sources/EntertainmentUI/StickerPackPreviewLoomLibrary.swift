import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import LottiePlayer
import TelegramMediaUtils
import FeatureNavigation
import InputDataUI
import ChatModeTypes
import InlineStickerLayer
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

func showEntertainmentSlowModeTooltip(_ slowMode: SlowMode, for view: NSView) {
    guard let errorText = slowMode.errorText else { return }
    let updateText: (@escaping (String) -> Bool) -> Void = { update in
        guard let validUntil = slowMode.validUntil else { return }
        var timer: SwiftSignalKit.Timer?
        timer = SwiftSignalKit.Timer(timeout: 0.1, repeat: true, completion: {
            let timeout = validUntil - Int32(Date().timeIntervalSince1970)
            if timeout <= 0 || !update(slowModeTooltipText(timeout)) {
                timer?.invalidate()
                timer = nil
            }
        }, queue: .mainQueue())
        timer?.start()
    }
    tooltip(for: view, text: errorText, rect: nil, updateText: updateText, updateBody: { body, text, width in
        LoomPlainTooltip.updateBody(body, text: text, maxWidth: width, filtersColorGlyphs: true)
    })
}

public enum StickerPackPreviewLoomLibrary {
    public static func make(context: any AccountContextProtocol, peerId: PeerId?, references: [StickerPackPreviewSource], source: StickerPackPreviewModalSource, analyticsContext: AnalyticsContext?, loadedPacks: [LoadedStickerPack]? = nil) -> (state: [String: Value], libraries: LoomLibraries, layers: LoomHostedLayerFactory) {
        let libraries = LoomLibraries([LoomTelegramLibraries.stickerPreview])
        let emoji = references.first.map {
            if case .emoji = $0 { return true }
            return false
        } ?? false
        let mode: String
        switch source {
        case .install: mode = "install"
        case .installGroupEmojiPack: mode = "groupSet"
        case .removeGroupEmojiPack: mode = "groupRemove"
        }

        let session = Session(context: context, peerId: peerId, analyticsContext: analyticsContext, emoji: emoji)
        libraries.implementSource("stickerPreview.packs") { _, _, update in
            let signal: Signal<[LoadedStickerPack], NoError>
            if let loadedPacks {
                signal = .single(loadedPacks)
            } else if references.isEmpty {
                let item = DispatchWorkItem { update(session.update([])) }
                DispatchQueue.main.async(execute: item)
                return { item.cancel() }
            } else {
                signal = combineLatest(references.map {
                    context.engine.stickers.loadedStickerPack(reference: $0.reference, forceActualized: true)
                })
            }
            let disposable = (session.origin.preservingPresentation(signal) |> deliverOnMainQueue).start(next: { packs in
                if packs.contains(where: { pack in
                    if case .fetching = pack { return true }
                    return false
                }) { return }
                update(session.update(packs))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("stickerPreview.chat") { _, _, update in
            let interaction = AppActions.perform(.entertainmentCurrentChatInteraction, context) ?? nil
            update(.record([
                "canSend": .bool(interaction != nil),
                "canSchedule": .bool(interaction != nil && interaction?.presentationSendPaidMessageStars == nil),
            ]))
            return {}
        }
        libraries.implementAction("stickerPreview.install") { args, _ in
            let signals = (args[0].asList ?? []).compactMap { id in
                session.packs[id.text].map { context.engine.stickers.addStickerPackInteractively(info: $0.info, items: $0.items) }
            }
            if !signals.isEmpty {
                _ = session.origin.preservingPresentation(combineLatest(signals)).start()
            }
        }
        libraries.implementAction("stickerPreview.archive") { args, _ in
            guard let pack = session.packs[args[0].text] else { return }
            _ = session.origin.preservingPresentation(context.engine.stickers.removeStickerPackInteractively(id: pack.info.id, option: .archive)).start()
        }
        libraries.implementAction("stickerPreview.send") { args, call in
            guard let file = session.file(pack: args[1], id: args[2]), file.maskData == nil,
                  !file.isPremiumSticker || context.isPremium,
                  let chat = AppActions.perform(.entertainmentCurrentChatInteraction, context) ?? nil else {
                call.send(args[0].text, [.bool(false)])
                return
            }
            let analytics = session.analytics()
            let presentation = analytics.beginPresentation()
            defer { presentation.end() }
            let scheduled = args[4].isTruthy
            if let slowMode = chat.presentationSlowMode, slowMode.hasLocked {
                if let view = call.origin as? NSView { showEntertainmentSlowModeTooltip(slowMode, for: view) }
                call.send(args[0].text, [.bool(false)])
            } else if !scheduled || chat.presentationSendPaidMessageStars == nil {
                EntertainmentUIHooks.shared.sendPackStickerObserved(chat, file: file, silent: args[3].isTruthy, scheduled: scheduled, analyticsContext: analytics)
                call.send(args[0].text, [.bool(true)])
            } else {
                call.send(args[0].text, [.bool(false)])
            }
        }
        libraries.implementAction("stickerPreview.peek") { _, call in
            guard let view = call.origin as? LoomView, let window = view.window as? Window else { return }
            let preview = StickerPackPressPreview(view: view) { [weak session] name in session?.media[name] }
            startModalPreviewHandle(preview, window: window, context: context)
        }
        libraries.implementAction("stickerPreview.insertEmoji") { args, call in
            guard let file = session.file(pack: args[1], id: args[2]), context.isPremium,
                  let chat = AppActions.perform(.entertainmentCurrentChatInteraction, context) ?? nil, chat.presentationIsNormalState else {
                call.send(args[0].text, [.bool(false)])
                return
            }
            let analytics = session.analytics()
            let presentation = analytics.beginPresentation()
            defer { presentation.end() }
            EntertainmentUIHooks.shared.appendPackEmojiObserved(chat, text: .makeAnimated(file, text: file.customEmojiText ?? ""), analyticsContext: analytics)
            chat.showEmojiUseTooltip()
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("stickerPreview.share") { args, _ in
            EntertainmentAppActions.shareLinkObserved(context, args[0].text, analyticsContext: session.analytics())
        }
        libraries.implementAction("stickerPreview.openBot") { _, _ in
            EntertainmentAppActions.openStickersBotObserved(context, analyticsContext: session.analytics())
        }
        libraries.implementAction("stickerPreview.premium") { args, call in
            let window = session.window(call)
            if args[0].text == "emoji" {
                FeatureNavigationAppActions.showPremiumBoardingObserved(context, window, .premiumEmoji, false, nil, analyticsContext: session.analytics())
            } else {
                AppActions.perform(.featureShowPremiumBoarding, context, (window, .premiumStickers, false, nil, nil))
            }
        }
        libraries.implementAction("stickerPreview.rename") { args, call in
            guard let pack = session.ownedPack(args[1]) else { return }
            let analytics = session.analytics()
            let journey = AnalyticsStickerJourney(context: analytics, entry: .packRename, source: .stickersSet)
            let event = args[0].text
            if let controller = StickerPackTitleController(context: context, title: L.stickerPack.previewModalControllerEditNameTitle, renaming: true, value: args[2].text, analyticsContext: analytics, journey: journey, apply: { title in
                call.send(event, [.string(title)])
                let submission = journey.beginSubmission()
                _ = analytics.preservingPresentation(context.engine.stickers.renameStickerSetWithResult(packReference: pack.reference, title: title)).start(next: { applied in
                    submission?.complete { applied ? .accepted : nil }
                }, error: { _ in
                    submission?.complete { .terminalFailure(.requestFailed) }
                }, completed: {
                    submission?.end()
                })
            }) {
                showModal(with: controller, for: session.window(call))
            }
        }
        libraries.implementAction("stickerPreview.editFile") { args, call in
            guard let pack = session.ownedPack(args[1]) else { return }
            session.editFile(pack: pack, operation: args[2].text, fileId: args[3].text, event: args[0].text, call: call)
        }
        libraries.implementAction("stickerPreview.deletePack") { args, _ in
            guard let pack = session.ownedPack(args[0]) else { return }
            _ = session.origin.preservingPresentation(context.engine.stickers.deleteStickerSet(packReference: pack.reference)).start()
        }
        libraries.implementAction("stickerPreview.deleteFile") { args, call in
            let event = args[0].text
            guard let pack = session.ownedPack(args[1]), let file = pack.files[args[2].text] else {
                call.send(event, [.bool(false)])
                return
            }
            let signal = context.engine.stickers.deleteStickerFromStickerSet(sticker: .stickerPack(stickerPack: pack.reference, media: file))
            _ = (session.origin.preservingPresentation(signal) |> deliverOnMainQueue).start(error: { _ in
                call.send(event, [.bool(false)])
            }, completed: { [weak session] in
                session?.removeFile(file, from: args[1].text)
                call.send(event, [.bool(true)])
            })
        }
        libraries.implementAction("stickerPreview.reorder") { args, _ in
            guard let pack = session.ownedPack(args[0]), let file = pack.files[args[1].text],
                  let index = args[2].asInt, pack.items.indices.contains(index) else { return }
            _ = session.origin.preservingPresentation(context.engine.stickers.reorderSticker(sticker: .standalone(media: file), position: index)).start()
        }
        let layers: LoomHostedLayerFactory = { [weak session] element in
            guard let session, let file = session.media[element.style.image] else { return nil }
            return StickerPackPreviewMedia(account: context.account, file: file, emoji: emoji, lite: context.isLite(emoji ? .emoji : .stickers), effect: element.style.image.hasPrefix("packEffect:"), mirrored: element.style.image.hasPrefix("packPremium:"))
        }
        return (["emoji": .bool(emoji), "mode": .string(mode), "linkPrefix": .string(context.meUrlPrefix), "limit": .int(stickerPackMaxStickers)], libraries, layers)
    }

    private struct Pack {
        let info: StickerPackCollectionInfo
        var items: [StickerPackItem]
        var files: [String: TelegramMediaFile]

        var reference: StickerPackReference { .id(id: info.id.id, accessHash: info.accessHash) }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let origin: AnalyticsContext
        let emoji: Bool
        private(set) var packs: [String: Pack] = [:]
        private(set) var media: [String: TelegramMediaFile] = [:]

        init(context: any AccountContextProtocol, peerId: PeerId?, analyticsContext: AnalyticsContext?, emoji: Bool) {
            self.context = context
            self.peerId = peerId ?? context.peerId
            self.origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId ?? context.peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
            self.emoji = emoji
        }

        func analytics() -> AnalyticsContext {
            Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: origin)
        }

        func file(pack: Value, id: Value) -> TelegramMediaFile? {
            packs[pack.text]?.files[id.text]
        }

        func ownedPack(_ id: Value) -> Pack? {
            guard let pack = packs[id.text], isOwnStickerPack(pack.info), !emoji else { return nil }
            return pack
        }

        func removeFile(_ file: TelegramMediaFile, from packId: String) {
            guard var pack = packs[packId] else { return }
            pack.items.removeAll { $0.file.fileId == file.fileId }
            pack.files.removeValue(forKey: String(file.fileId.id))
            packs[packId] = pack
        }

        func window(_ call: LoomCall) -> Window {
            (call.origin as? NSView)?.window as? Window ?? context.window
        }

        func update(_ loaded: [LoadedStickerPack]) -> Value {
            packs.removeAll(keepingCapacity: true)
            media.removeAll(keepingCapacity: true)
            var records: [Value] = []
            for case let .result(accessor, items, installed) in loaded {
                let info = accessor._parse()
                let id = String(info.id.id)
                guard packs[id] == nil else { continue }
                var files: [String: TelegramMediaFile] = [:]
                var stickers: [Value] = []
                for item in items {
                    let file = item.file._parse()
                    let fileId = String(file.fileId.id)
                    guard files[fileId] == nil else { continue }
                    files[fileId] = file
                    let suffix = "\(id)/\(fileId)"
                    let name = "packFile:" + suffix
                    media[name] = file
                    let size = file.dimensions?.size ?? NSMakeSize(60, 60)
                    let fitted = size.aspectFitted(NSMakeSize(60, 60))
                    let preview = "packPremium:" + suffix
                    let effect = "packEffect:" + suffix
                    let previewSize = size.aspectFitted(NSMakeSize(350 / 2.2, 350 / 2.2))
                    let effectSize = file.premiumEffect?.dimensions.size.aspectFitted(NSMakeSize(previewSize.width * 1.5, previewSize.height * 1.5)) ?? .zero
                    if file.isPremiumSticker {
                        media[preview] = file
                        if let resource = file.premiumEffect?.resource {
                            media[effect] = file.withUpdatedResource(resource)
                        }
                    }
                    stickers.append(.record([
                        "id": .string(fileId), "media": .string(name), "preview": .string(preview), "effect": .string(effect),
                        "label": .string((emoji ? file.customEmojiText : file.stickerText) ?? ""),
                        "premium": .bool(file.isPremiumSticker), "mask": .bool(file.maskData != nil),
                        "width": .double(Double(fitted.width)), "height": .double(Double(fitted.height)),
                        "previewWidth": .double(Double(previewSize.width)), "previewHeight": .double(Double(previewSize.height)),
                        "effectWidth": .double(Double(effectSize.width)), "effectHeight": .double(Double(effectSize.height)),
                    ]))
                }
                packs[id] = Pack(info: info, items: items, files: files)
                records.append(.record([
                    "id": .string(id), "title": .string(info.title), "name": .string(info.shortName),
                    "installed": .bool(installed), "own": .bool(isOwnStickerPack(info)),
                    "files": .list(stickers),
                ]))
            }
            return .record(["status": .string(records.isEmpty ? "missing" : "loaded"), "packs": .list(records)])
        }

        private func anchor(_ call: LoomCall, id: String) -> Control? {
            (call.origin as? LoomView)?.popoverAnchor(id: id)
        }

        func editFile(pack: Pack, operation: String, fileId: String, event: String, call: LoomCall) {
            let analytics = analytics()
            let window = window(call)
            let context = context
            let presentation = analytics.beginPresentation()
            defer { presentation.end() }
            if operation == "replace", let file = pack.files[fileId] {
                let journey = AnalyticsStickerJourney(context: analytics, entry: .packReplace, source: .stickersSet)
                let emojis = pack.items.first(where: { $0.file.fileId == file.fileId })?.getStringRepresentationsOfIndexKeys() ?? []
                EntertainmentAppActions.makeStickerImageObserved(context, window, analyticsContext: analytics, journey: journey, doneMenu: nil, completion: { image in
                    let signal = context.engine.stickers.replaceStickerWithResult(previousSticker: .stickerPack(stickerPack: pack.reference, media: file), sticker: importSticker(image, emojis: emojis))
                    Self.submit(signal, operation: operation, analytics: analytics, journey: journey, window: window, event: event, call: call)
                })
            } else if pack.items.count < stickerPackMaxStickers {
                if operation == "create" {
                    let journey = AnalyticsStickerJourney(context: analytics, entry: .packAddImage, source: .stickersSet)
                    EntertainmentAppActions.makeStickerImageObserved(context, window, analyticsContext: analytics, journey: journey, doneMenu: nil, completion: { image in
                        let signal = context.engine.stickers.addStickerToStickerSet(packReference: pack.reference, sticker: importSticker(image))
                        Self.submit(signal, operation: operation, analytics: analytics, journey: journey, window: window, event: event, call: call)
                    })
                } else if operation == "existing" {
                    let journey = AnalyticsStickerJourney(context: analytics, entry: .packAddExisting, source: .stickersSet)
                    guard let control = anchor(call, id: "addSticker") else { return }
                    showExistingStickerPicker(context: context, control: control, analyticsContext: analytics, journey: journey, picked: { file in
                        let signal = context.engine.stickers.addStickerToStickerSet(packReference: pack.reference, sticker: importSticker(existing: file))
                        Self.submit(signal, operation: operation, analytics: analytics, journey: journey, window: window, event: event, call: call)
                    })
                }
            }
        }

        private static func submit<E>(_ signal: Signal<Bool, E>, operation: String, analytics: AnalyticsContext, journey: AnalyticsStickerJourney, window: Window, event: String, call: LoomCall) {
            let submission = journey.beginSubmission()
            _ = analytics.preservingPresentation(showModalProgress(signal: signal, for: window) |> deliverOnMainQueue).start(next: { accepted in
                submission?.complete { accepted ? .accepted : .terminalFailure(.requestFailed) }
                call.send(event, [.string(operation), .bool(accepted)])
            }, error: { _ in
                submission?.complete { .terminalFailure(.requestFailed) }
                submission?.end()
                call.send(event, [.string(operation), .bool(false)])
            }, completed: {
                submission?.end()
            })
        }
    }
}

private final class StickerPackPressPreview: ModalPreviewProtocol {
    private weak var view: LoomView?
    private let file: (String) -> TelegramMediaFile?

    init(view: LoomView, file: @escaping (String) -> TelegramMediaFile?) {
        self.view = view
        self.file = file
    }

    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)? {
        guard let view else { return nil }
        let location = view.convert(point, from: nil)
        guard view.visibleRect.contains(location) else { return nil }

        func media(in element: Element) -> TelegramMediaFile? {
            if element.kind == .media && view.rect(of: element).contains(location) {
                return file(element.style.image)
            }
            return element.children.lazy.compactMap(media).first
        }

        guard let file = media(in: view.runtime.root) else { return nil }
        let reference = (file.emojiReference ?? file.stickerReference).map { FileMediaReference.stickerPack(stickerPack: $0, media: file) } ?? .standalone(media: file)
        let kind: EntertainmentPreviewKind
        if file.isVideoSticker && !file.isWebm {
            kind = .gif
        } else if file.isAnimatedSticker || file.isWebm || file.isCustomEmoji {
            kind = .animatedSticker
        } else if file.isStaticSticker {
            kind = .sticker
        } else {
            return nil
        }
        return (.file(reference, EntertainmentUIHooks.shared.previewViewType(kind)), nil)
    }
}

private final class StickerPackPreviewMedia: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let file: TelegramMediaFile
    private let emoji: Bool
    private let lite: Bool
    private let effect: Bool
    private let mirrored: Bool
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var badge: CALayer?
    private var tint: NSColor?
    private var size: CGSize = .zero

    init(account: Account, file: TelegramMediaFile, emoji: Bool, lite: Bool, effect: Bool, mirrored: Bool) {
        self.account = account
        self.file = file
        self.emoji = emoji
        self.lite = lite
        self.effect = effect
        self.mirrored = mirrored
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let color = (theme.colors["text"].flatMap { NSColor(cgColor: $0) }) ?? .labelColor
        guard size.width > 0, size.height > 0 else { return }
        if self.size != size || tint != color {
            updateSticker(size: size, color: color)
        }
        updateBadge(visible: element.style.value != 0)
    }

    private func updateSticker(size: CGSize, color: NSColor) {
        self.size = size
        tint = color
        sticker?.removeFromSuperlayer()
        badge = nil
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: lite && !mirrored && !effect ? .framesCount(1) : .loop, textColor: color, fetchMode: emoji ? .whileVisible : .always)
        current.superview = view
        current.frame = CGRect(origin: .zero, size: size)
        current.masksToBounds = true
        if mirrored || effect { current.transform = CATransform3DMakeScale(-1, 1, 1) }
        current.isVisibleForFetching = true
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
    }

    private func updateBadge(visible: Bool) {
        guard let sticker else { return }
        if visible, badge == nil {
            let badge = CALayer()
            badge.frame = CGRect(x: 3, y: 3, width: 20, height: 20)
            badge.zPosition = 1
            sticker.addSublayer(badge)
            self.badge = badge
            let apply: (CGImage) -> Bool = { [weak badge] image in
                guard let badge, let color = stickerEditBadgeColor(image) else { return false }
                badge.contents = stickerEditBadgeImage(color)
                return true
            }
            if let contents = sticker.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID,
               apply(contents as! CGImage) { return }
            sticker.contentDidUpdate = { [weak sticker] image in
                if apply(image) { sticker?.contentDidUpdate = nil }
            }
        } else if !visible, let badge {
            sticker.contentDidUpdate = nil
            badge.removeFromSuperlayer()
            self.badge = nil
        }
    }
}

func stickerEditBadgeColor(_ image: CGImage) -> NSColor? {
    let side = 16
    let size = CGFloat(side)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else {
        return nil
    }
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    context.draw(image, in: CGRect(x: -size / 2, y: -size / 2, width: size * 1.8, height: size * 1.8))

    let pixels = data.assumingMemoryBound(to: UInt8.self)
    var r: CGFloat = 0
    var g: CGFloat = 0
    var b: CGFloat = 0
    for i in 0 ..< side * side {
        r += CGFloat(pixels[i * 4])
        g += CGFloat(pixels[i * 4 + 1])
        b += CGFloat(pixels[i * 4 + 2])
    }
    let total = CGFloat(side * side) * 255
    r /= total
    g /= total
    b /= total

    let saturation: CGFloat = 1.7
    let rw = (1 - saturation) * 0.3086
    let gw = (1 - saturation) * 0.6094
    let bw = (1 - saturation) * 0.0820
    let clamp: (CGFloat) -> CGFloat = { min(1, max(0, $0)) }
    let red = clamp((rw + saturation) * r + gw * g + bw * b) * 0.9 + 0.1
    let green = clamp(rw * r + (gw + saturation) * g + bw * b) * 0.9 + 0.1
    let blue = clamp(rw * r + gw * g + (bw + saturation) * b) * 0.9 + 0.1

    var color = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    if color.lightness > 0.8 {
        color = color.withMultipliedBrightnessBy(0.8)
    }
    return color
}

func stickerEditBadgeImage(_ color: NSColor) -> CGImage? {
    return generateImage(NSMakeSize(20, 20), rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: size.bounds)
        ctx.setFillColor(NSColor.white.cgColor)
        let dot: CGFloat = 2.2
        for i in 0 ..< 3 {
            ctx.fillEllipse(in: NSMakeRect(5.4 + CGFloat(i) * 3.5, (size.height - dot) / 2, dot, dot))
        }
    })
}
