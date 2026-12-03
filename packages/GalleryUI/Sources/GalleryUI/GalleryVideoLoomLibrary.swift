import Cocoa
import ColorPalette
import FoundationUtils
import InAppSettings
import InlineStickerLayer
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import RangeSet
import ShortPeerRow
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramMedia
import TelegramMediaPlayer
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

final class GalleryVideoImages: LoomImageSource {
    private static let ratePrefix = "galleryVideo:rate:"
    private static let previewPrefix = "galleryVideo:preview:"

    private let fallback: LoomImageSource?
    private var rateCache: (rate: String, scale: CGFloat, image: CGImage)?
    private var previewImage: CGImage?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func updatePreview(_ image: CGImage?) {
        previewImage = image
    }

    func rateImageSize(for rate: String) -> NSSize {
        let image = cachedRateImage(rate)
        return image.backingSize
    }

    private func cachedRateImage(_ rate: String) -> CGImage {
        let scale = System.backingScale
        if let cached = rateCache, cached.rate == rate, cached.scale == scale {
            return cached.image
        }
        let image = optionsRateImage(rate: rate, color: .white, isLarge: true)
        rateCache = (rate: rate, scale: scale, image: image)
        return image
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.ratePrefix) || name.hasPrefix(Self.previewPrefix) || fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.ratePrefix) {
            let rate = String(name.dropFirst(Self.ratePrefix.count))
            update(cachedRateImage(rate), false)
            return nil
        }
        if name.hasPrefix(Self.previewPrefix) {
            update(previewImage, false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

final class GalleryVideoLoomLibrary {
    private let context: any AccountContextProtocol
    private let avatars: LoomPeerAvatars
    private let images: GalleryVideoImages
    private let state: ValuePromise<Value>
    private var snapshot: [String: Value]
    private var anchors: [String: Control] = [:]
    private let bufferingIndicatorDisposable = MetaDisposable()
    private let bufferingIndicatorPromise = Promise<Bool>(false)
    private var adMaxTimer: SwiftSignalKit.Timer?
    private var adClockTimer: SwiftSignalKit.Timer?
    private var adMessage: Message?
    private var adArguments: SVideoAdsArguments?
    private var adMenuClock = GallerySponsorMenuClock()
    private var previewSeq: Int = 0
    private var currentStatus: MediaPlayerStatus?
    let clocks: GalleryVideoClocks
    private var isStreamable: Bool = true
    private var viewportSize: NSSize = NSMakeSize(640, 360)
    private var lastControlsPanelRect: (rect: NSRect, viewport: NSSize)?
    private var pipWindowDragOrigin: NSPoint?
    private var isInOptionsMenu = false

    weak var loomView: LoomView?
    weak var mediaPlayer: (UniversalVideoContentView & NSView)?
    var interactions: SVideoInteractions?
    var windowProvider: (() -> Window?)?
    var onStatusUpdated: ((MediaPlayerStatus) -> Void)?
    var onHideLivePreview: (() -> Void)?

    var isInMenu: Bool { isInOptionsMenu || adMenuClock.isOpen }
    private(set) var isScrubbing: Bool = false

    init(context: any AccountContextProtocol) {
        self.context = context
        self.avatars = LoomPeerAvatars(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(13) })
        self.images = GalleryVideoImages(fallback: avatars)
        let clocks = GalleryVideoClocks()
        self.clocks = clocks
        let clockLabels = clocks.update(timestamp: 0, duration: 0, font: .medium(11))
        let rateText = String(format: "%.1fx", FastSettings.playingVideoRate)
        let rateSize = images.rateImageSize(for: rateText)
        let volumeIconWidth = Int(theme.icons.videoPlayerVolume.backingSize.width)
        self.snapshot = [
            "status": .string("paused"),
            "bufferingWhilePlaying": .bool(false),
            "showBuffering": .bool(false),
            "timestamp": .double(0),
            "elapsedClock": clockLabels.elapsed,
            "durationClock": clockLabels.duration,
            "duration": .double(0),
            "generationTimestamp": .double(0),
            "seekId": .int(0),
            "baseRate": .double(FastSettings.playingVideoRate),
            "volume": .double(Double(FastSettings.volumeRate)),
            "volumeIconWidth": .int(volumeIconWidth),
            "bufferingRanges": .list([]),
            "playback": .null,
            "controlsHidden": .bool(false),
            "isControlsLimited": .bool(false),
            "isPip": .bool(false),
            "isPipMode": .bool(false),
            "isFullscreen": .bool(false),
            "rateText": .string(rateText),
            "hasQualities": .bool(false),
            "qualityIcon": .string("auto"),
            "optionsWidth": .int(Int(rateSize.width)),
            "optionsHeight": .int(Int(rateSize.height)),
            "previewVisible": .bool(false),
            "previewImage": .string(""),
            "previewWidth": .int(0),
            "previewHeight": .int(0),
            "previewFraction": .double(0),
            "previewTime": .int(0),
            "adVisible": .bool(false),
            "adId": .int(0),
            "adHeight": .int(54),
            "adAvatar": .string(""),
            "adTitle": .string(""),
            "adSpans": .list([]),
            "adDeadline": .double(0),
            "adPausedAt": .null,
            "adClock": .double(0),
            "adMinDuration": .double(15),
            "adSponsorInfo": .string(""),
            "adAdditionalInfo": .string(""),
            "isPremium": .bool(context.isPremium),
            "premiumIsBlocked": .bool(context.premiumIsBlocked),
        ]
        self.state = ValuePromise(.record(snapshot))
        bufferingIndicatorDisposable.set(bufferingIndicatorPromise.get().start(next: { [weak self] show in
            self?.set(["showBuffering": .bool(show)])
        }))
    }

    deinit {
        bufferingIndicatorDisposable.dispose()
        adMaxTimer?.invalidate()
        adClockTimer?.invalidate()
    }

    func make() -> (libraries: LoomLibraries, images: LoomImageSource) {
        let libraries = LoomLibraries([LoomTelegramLibraries.galleryVideo])
        libraries.implementSource("galleryVideo.state") { [self] _, _, update in
            let disposable = state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("galleryVideo.playOrPause") { [self] _, _ in
            interactions?.playOrPause()
            if snapshot["isPipMode"]?.isTruthy == true {
                onHideLivePreview?()
            }
        }
        libraries.implementAction("galleryVideo.seek") { [self] args, _ in
            guard let target = args.first?.asDouble else { return }
            if let status = currentStatus {
                let clamped = min(max(0, target), status.duration)
                let updated = status.withUpdatedTimestamp(clamped)
                onStatusUpdated?(updated)
                interactions?.rewind(clamped)
            } else {
                interactions?.rewind(max(0, target))
            }
        }
        libraries.implementAction("galleryVideo.setVolume") { [self] args, _ in
            guard let value = args.first?.asDouble else { return }
            interactions?.volume(Float(min(1, max(0, value))))
        }
        libraries.implementAction("galleryVideo.scrubStart") { [self] _, _ in
            isScrubbing = true
            set(["previewVisible": .bool(false)])
            interactions?.pause()
        }
        libraries.implementAction("galleryVideo.scrub") { [self] args, _ in
            guard args.count >= 2, let fraction = args[0].asDouble else { return }
            let live = args[1].isTruthy
            let clamped = min(1, max(0, fraction))
            let duration = currentStatus?.duration ?? snapshot["duration"]?.asDouble ?? 0
            if live {
                set(["previewVisible": .bool(false)])
                interactions?.pause()
            } else {
                set([
                    "previewFraction": .double(clamped),
                    "previewTime": .int(Int(round(duration * clamped))),
                ])
                interactions?.play()
            }
            interactions?.scrobbling(duration * Double(Float(clamped)))
        }
        libraries.implementAction("galleryVideo.scrubEnd") { [self] args, _ in
            let live = args.first?.isTruthy == true
            if live {
                isScrubbing = false
                onHideLivePreview?()
            } else {
                set(["previewVisible": .bool(false)])
            }
            interactions?.scrobbling(nil)
            if live {
                interactions?.play()
            }
        }
        libraries.implementAction("galleryVideo.toggleFullscreen") { [self] _, _ in
            interactions?.toggleFullScreen()
        }
        libraries.implementAction("galleryVideo.togglePip") { [self] _, _ in
            interactions?.togglePictureInPicture()
        }
        libraries.implementAction("galleryVideo.closePip") { [self] _, _ in
            interactions?.closePictureInPicture()
        }
        libraries.implementAction("galleryVideo.showOptions") { [self] args, call in
            showOptionsMenu(anchorId: args.first?.text ?? "options", call: call)
        }
        libraries.implementAction("galleryVideo.showAdMenu") { [self] args, call in
            showAdMenu(anchorId: args.first?.text ?? "adPill", items: args.count > 1 ? args[1].asList ?? [] : [], event: args.count > 2 ? args[2].text : "adMenuPick", call: call)
        }
        libraries.implementAction("galleryVideo.invokeAd") { [self] _, _ in
            guard let message = adMessage else { return }
            adArguments?.invoke(message)
        }
        libraries.implementAction("galleryVideo.copyAdInfo") { [self] args, _ in
            let kind = args.first?.text ?? "sponsor"
            let text = kind == "additional" ? adMessage?.adAttribute?.additionalInfo : adMessage?.adAttribute?.sponsorInfo
            if let text, !text.isEmpty {
                copyToClipboard(text)
            }
        }
        libraries.implementAction("galleryVideo.showAdAbout") { [self] _, _ in
            guard let window = currentWindow() else { return }
            AppActions.perform(.galleryShowAdAbout, context, window)
        }
        libraries.implementAction("galleryVideo.reportAd") { [self] _, _ in
            reportActiveAd()
        }
        libraries.implementAction("galleryVideo.disableAds") { [self] _, _ in
            _ = context.engine.accountData.updateAdMessagesEnabled(enabled: false).startStandalone()
            setAd(message: nil, arguments: nil)
        }
        libraries.implementAction("galleryVideo.showPremiumNoAds") { [self] _, _ in
            guard let window = currentWindow() else { return }
            AppActions.perform(.featureShowPremiumBoarding, context, (window, .noAds, true, nil, nil))
        }
        libraries.implementAction("galleryVideo.nextAd") { [self] _, _ in
            guard let message = adMessage else { return }
            if let arguments = adArguments {
                arguments.removeAd(message, false, false)
            } else {
                setAd(message: nil, arguments: nil)
            }
        }
        libraries.implementAction("galleryVideo.movePipWindow") { [self] args, _ in
            guard args.count >= 3, let dx = args[0].asDouble, let dy = args[1].asDouble else { return }
            let ended = args[2].isTruthy
            guard let window = loomView?.window else { return }
            if pipWindowDragOrigin == nil {
                pipWindowDragOrigin = window.frame.origin
            }
            if let origin = pipWindowDragOrigin {
                window.setFrameOrigin(NSPoint(x: origin.x + CGFloat(dx), y: origin.y - CGFloat(dy)))
            }
            if ended {
                pipWindowDragOrigin = nil
            }
        }
        return (libraries, images)
    }

    var isPipMode: Bool {
        snapshot["isPipMode"]?.isTruthy == true
    }

    func insideControls(in container: NSView, at point: NSPoint) -> Bool {
        if isScrubbing {
            return true
        }
        let controlsHidden = snapshot["controlsHidden"]?.isTruthy == true
        if snapshot["isPipMode"]?.isTruthy == true {
            if NSPointInRect(point, container.bounds) {
                return !controlsHidden
            }
            return false
        }
        guard let loomView else { return false }
        let local = loomView.convert(point, from: container)
        if let ad = loomView.element(id: "adCard"), loomView.rect(of: ad).contains(local) {
            return true
        }
        if !controlsHidden, let panel = loomView.element(id: "controlsPanel") {
            let rect = loomView.rect(of: panel)
            lastControlsPanelRect = (rect, loomView.bounds.size)
            return rect.contains(local)
        }
        if let cached = lastControlsPanelRect, cached.viewport == loomView.bounds.size {
            return cached.rect.contains(local)
        }
        return false
    }

    func setViewportSize(_ size: NSSize) {
        viewportSize = size
        if let adMessage {
            set(["adHeight": .int(measureAdHeight(message: adMessage, width: currentAdWidth()))])
        }
    }

    func setIsStreamable(_ value: Bool) {
        isStreamable = value
    }

    func setIsControlsLimited(_ value: Bool) {
        set(["isControlsLimited": .bool(value)])
    }

    func setControlsHidden(_ hidden: Bool) {
        var patch: [String: Value] = ["controlsHidden": .bool(hidden)]
        if hidden {
            patch["previewVisible"] = .bool(false)
        }
        set(patch)
    }

    func setControlsStyle(_ style: SVideoControlsStyle) {
        set([
            "isPip": .bool(style.isPip),
            "isFullscreen": .bool(style.isFullScreen),
        ])
    }

    func setPipMode(_ isPipMode: Bool) {
        var patch: [String: Value] = ["isPipMode": .bool(isPipMode)]
        if let adMessage {
            let width = isPipMode ? max(0, viewportSize.width - 40) : currentControlsWidth()
            patch["adHeight"] = .int(measureAdHeight(message: adMessage, width: width))
        }
        set(patch)
    }

    func setStatus(_ status: MediaPlayerStatus?) {
        let oldValue = currentStatus
        currentStatus = status
        if let status {
            switch status.status {
            case .buffering:
                bufferingIndicatorPromise.set(.single(isStreamable) |> delay(0.2, queue: Queue.mainQueue()))
            default:
                bufferingIndicatorPromise.set(.single(false))
            }
            let statusName: String
            let whilePlaying: Bool
            var playbackValue: Value = .null
            switch status.status {
            case .playing:
                statusName = "playing"
                whilePlaying = false
                if status.duration > 0, !status.generationTimestamp.isZero {
                    let animated = oldValue?.seekId == status.seekId && (oldValue?.timestamp ?? 0) <= status.timestamp && status != oldValue
                    if animated || oldValue == nil || oldValue?.status != status.status {
                        playbackValue = .record([
                            "duration": .double(status.duration),
                            "begin": .double(status.generationTimestamp),
                            "offset": .double(status.timestamp),
                            "speed": .double(status.baseRate),
                            "seek": .int(status.seekId),
                        ])
                    } else if let existing = snapshot["playback"] {
                        playbackValue = existing
                    }
                }
            case .paused:
                statusName = "paused"
                whilePlaying = false
            case let .buffering(_, playing):
                statusName = "buffering"
                whilePlaying = playing
            }
            let clockLabels = clocks.update(timestamp: status.timestamp, duration: status.duration, font: .medium(11))
            var patch: [String: Value] = [
                "status": .string(statusName),
                "bufferingWhilePlaying": .bool(whilePlaying),
                "timestamp": .double(status.timestamp),
                "elapsedClock": clockLabels.elapsed,
                "durationClock": clockLabels.duration,
                "duration": .double(status.duration),
                "generationTimestamp": .double(status.generationTimestamp),
                "seekId": .int(status.seekId),
                "baseRate": .double(status.baseRate),
                "volume": .double(Double(status.volume)),
                "playback": playbackValue,
            ]
            for (k, v) in optionsPatch() {
                patch[k] = v
            }
            set(patch)
        } else {
            bufferingIndicatorPromise.set(.single(isStreamable))
            let clockLabels = clocks.update(timestamp: snapshot["timestamp"]?.asDouble ?? 0, duration: 0, font: .medium(11))
            set([
                "status": .string("paused"),
                "bufferingWhilePlaying": .bool(false),
                "duration": .double(0),
                "elapsedClock": clockLabels.elapsed,
                "durationClock": clockLabels.duration,
                "playback": .null,
            ])
        }
    }

    func setBufferingStatus(_ bufferingStatus: (RangeSet<Int64>, Int64)?) {
        guard let ranges = bufferingStatus else {
            set(["bufferingRanges": .list([])])
            return
        }
        guard ranges.1 != 0 else { return }
        var out: [Value] = []
        for range in ranges.0.ranges {
            let low = Double(range.lowerBound) / Double(ranges.1)
            let high = Double(range.upperBound) / Double(ranges.1)
            let lower = min(low, high)
            let upper = max(low, high)
            if lower < upper {
                out.append(.list([.double(lower), .double(upper)]))
            }
        }
        set(["bufferingRanges": .list(out)])
    }

    func refreshOptions() {
        set(optionsPatch())
    }

    func updatePreviewFrame(_ image: CGImage?, size: NSSize) {
        images.updatePreview(image)
        if image != nil {
            previewSeq += 1
            set([
                "previewVisible": .bool(true),
                "previewImage": .string("galleryVideo:preview:\(previewSeq)"),
                "previewWidth": .int(Int(size.width.rounded())),
                "previewHeight": .int(Int(size.height.rounded())),
            ])
        } else {
            set([
                "previewVisible": .bool(false),
                "previewImage": .string(""),
            ])
        }
    }

    func hidePreview() {
        images.updatePreview(nil)
        set([
            "previewVisible": .bool(false),
            "previewImage": .string(""),
        ])
    }

    func setAd(message: Message?, arguments: SVideoAdsArguments?) {
        adMaxTimer?.invalidate()
        adMaxTimer = nil
        adMessage = message
        adArguments = arguments
        guard let message else {
            adMenuClock.replaceAd(deadline: nil)
            publishAdClock(at: Date().timeIntervalSince1970, changes: [
                "adVisible": .bool(false),
                "adPausedAt": .null,
                "adAvatar": .string(""),
                "adTitle": .string(""),
                "adSpans": .list([]),
                "adSponsorInfo": .string(""),
                "adAdditionalInfo": .string(""),
            ])
            return
        }
        if let author = message.author {
            avatars.update([author])
        }
        let attr = makeAdAttributedText(message)
        let spans = Self.spans(attr)
        let minDuration = Double(message.adAttribute?.minDisplayDuration ?? 15)
        let now = Date().timeIntervalSince1970
        let deadline = now + minDuration
        adMenuClock.replaceAd(deadline: deadline)
        let adHeight = measureAdHeight(message: message, width: currentAdWidth())
        publishAdClock(at: now, changes: [
            "adVisible": .bool(true),
            "adId": .int(adMenuClock.adId),
            "adHeight": .int(adHeight),
            "adAvatar": .string(message.author.map { LoomPeerAvatars.name($0.id) } ?? ""),
            "adTitle": .string(message.author?.displayTitle ?? ""),
            "adSpans": spans,
            "adDeadline": .double(deadline),
            "adPausedAt": .null,
            "adMinDuration": .double(minDuration),
            "adSponsorInfo": .string(message.adAttribute?.sponsorInfo ?? ""),
            "adAdditionalInfo": .string(message.adAttribute?.additionalInfo ?? ""),
            "isPremium": .bool(context.isPremium),
            "premiumIsBlocked": .bool(context.premiumIsBlocked),
        ])
        arguments?.markAsSeen(message)
        let maxDuration = Double(message.adAttribute?.maxDisplayDuration ?? 30)
        adMaxTimer = SwiftSignalKit.Timer(timeout: maxDuration, repeat: false, completion: { [weak arguments] in
            arguments?.maybeNext(message)
        }, queue: .mainQueue())
        adMaxTimer?.start()
    }

    func send(_ event: String) {
        _ = loomView?.handle(event)
    }

    private func currentControlsWidth() -> CGFloat {
        viewportSize.width < 300 ? 220 : min(max(0, viewportSize.width - 10), 510)
    }

    private func currentAdWidth() -> CGFloat {
        snapshot["isPipMode"]?.isTruthy == true ? max(0, viewportSize.width - 40) : currentControlsWidth()
    }

    private func makeAdAttributedText(_ message: Message) -> NSMutableAttributedString {
        let attr = (AppActions.perform(.galleryMakeAdMessageText, context, message) ?? NSAttributedString(string: message.text)).mutableCopy() as! NSMutableAttributedString
        InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: message.entities, isPremium: context.isPremium)
        return attr
    }

    private func measureAdHeight(message: Message, width: CGFloat) -> Int {
        let textWidth = max(1, width - 106)
        let title = NSAttributedString.initialize(string: message.author?.displayTitle, color: .white, font: .medium(.text))
        let titleHeight = TextSystem.shapeAttributedText(title, maxWidth: textWidth, alignment: .natural, lineLimit: 1)?.size.height ?? 0
        let bodyHeight = Self.measureAdBodyHeight(makeAdAttributedText(message), width: textWidth)
        return Int(ceil(8 + titleHeight + 2 + bodyHeight + 8))
    }

    private static func measureAdBodyHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        let range = NSRange(location: 0, length: text.length)
        let prepared = NSMutableAttributedString(attributedString: text)
        prepared.removeAttribute(.strikethroughStyle, range: range)
        text.enumerateAttribute(TextInputAttributes.embedded, in: range) { value, itemRange, _ in
            guard let value, value is AnyHashable else { return }
            prepared.addAttribute(.foregroundColor, value: NSColor.clear, range: itemRange)
        }
        var blocks: [TextSystem.AttributedParagraphBlock] = []
        text.enumerateAttribute(TextInputAttributes.quote, in: range) { value, itemRange, _ in
            guard let quote = value as? TextViewBlockQuoteData else { return }
            let header = quote.header.map { CGSize(width: $0.0.size.width, height: 20) } ?? .zero
            blocks.append(.init(range: itemRange, padding: quote.space, trailingInset: 20, headerSize: header))
        }
        return TextSystem.shapeAttributedParagraph(prepared, width: width, blocks: blocks, defaultFont: .normal(.text)).size.height
    }

    private func optionsPatch() -> [String: Value] {
        let rateText = String(format: "%.1fx", FastSettings.playingVideoRate)
        if let mediaPlayer, let quality = mediaPlayer.videoQualityState(), !quality.available.isEmpty {
            let iconKey: String
            let assetName: String
            switch quality.preferred {
            case .auto:
                iconKey = "auto"
                assetName = "Icon_VideoSettings_Auto"
            case let .quality(size):
                if roundToStandardQuality(size: size) >= 720 {
                    iconKey = "hd"
                    assetName = "Icon_VideoSettings_HD"
                } else {
                    iconKey = "sd"
                    assetName = "Icon_VideoSettings_SD"
                }
            }
            let iconSize = NSImage(named: assetName)?.size ?? NSMakeSize(24, 24)
            return [
                "rateText": .string(rateText),
                "hasQualities": .bool(true),
                "qualityIcon": .string(iconKey),
                "optionsWidth": .int(Int(iconSize.width)),
                "optionsHeight": .int(Int(iconSize.height)),
            ]
        }
        let size = images.rateImageSize(for: rateText)
        return [
            "rateText": .string(rateText),
            "hasQualities": .bool(false),
            "qualityIcon": .string("auto"),
            "optionsWidth": .int(Int(size.width)),
            "optionsHeight": .int(Int(size.height)),
        ]
    }

    private func showOptionsMenu(anchorId: String, call: LoomCall) {
        guard let anchorView = anchor(anchorId, call: call), let window = anchorView.window else { return }
        let menu = ContextMenu(presentation: .current(darkPalette))
        menu.onShow = { [weak self] _ in
            self?.isInOptionsMenu = true
        }
        menu.onClose = { [weak self] in
            self?.isInOptionsMenu = false
        }
        menu.delegate = menu

        let customItem = ContextMenuItem(String(format: "%.1fx", FastSettings.playingVideoRate), image: NSImage(cgImage: generateEmptySettingsIcon(), size: NSMakeSize(24, 24)))
        menu.addItem(GalleryHooks.shared.makeRateMenuItem(FastSettings.playingVideoRate, 0.2, 2.5, 1, { [weak self] value, _ in
            customItem.title = String(format: "%.1fx", value)
            self?.interactions?.setBaseRate(value)
            self?.refreshOptions()
        }))
        menu.addItem(customItem)

        if FastSettings.playingVideoRate != 1.0 {
            menu.addItem(ContextSeparatorItem())
            menu.addItem(ContextMenuItem(L.playbackSpeed.setToDefault, handler: { [weak self] in
                self?.interactions?.setBaseRate(1.0)
                self?.refreshOptions()
            }, itemImage: MenuAnimation.menu_reset.value))
        }

        menu.addItem(ContextSeparatorItem())

        if let mediaPlayer, let quality = mediaPlayer.videoQualityState() {
            menu.addItem(ContextMenuItem(L.video.qualityAuto, handler: { [weak self, weak mediaPlayer] in
                FastSettings.videoQuality = .auto
                mediaPlayer?.setVideoQuality(.auto)
                self?.refreshOptions()
            }, state: quality.preferred == .auto ? .on : nil))

            for value in quality.available {
                menu.addItem(ContextMenuItem("\(roundToStandardQuality(size: value))p", handler: { [weak self, weak mediaPlayer] in
                    FastSettings.videoQuality = .quality(value)
                    mediaPlayer?.setVideoQuality(.quality(value))
                    self?.refreshOptions()
                }, state: quality.preferred == .quality(value) ? .on : nil))
            }
        }

        menu.appearance = darkPalette.appearance
        let event = NSApp.currentEvent ?? NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: anchorView.convert(NSPoint(x: anchorView.bounds.midX, y: anchorView.bounds.midY), to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )
        if let event {
            AppMenu.show(menu: menu, event: event, for: anchorView)
        }
    }

    private func showAdMenu(anchorId: String, items: [Value], event: String, call: LoomCall) {
        guard let anchorView = anchor(anchorId, call: call), anchorView.window != nil, adMessage != nil else { return }
        let adId = adMenuClock.adId
        let token = UUID()
        let menu = ContextMenu(presentation: .current(darkPalette))
        menu.onShow = { [weak self] _ in
            self?.adMenuDidOpen(token, adId: adId)
        }
        menu.onClose = { [weak self] in
            self?.adMenuDidClose(token)
        }
        menu.delegate = menu
        fillAdMenu(menu, items: items, event: event, adId: adId)
        menu.appearance = darkPalette.appearance
        if let event = NSApp.currentEvent {
            AppMenu.show(menu: menu, event: event, for: anchorView)
        }
    }

    private func fillAdMenu(_ menu: ContextMenu, items: [Value], event: String, adId: Int) {
        for value in items {
            guard case let .record(record) = value else { continue }
            if record["separator"]?.isTruthy == true {
                menu.addItem(ContextSeparatorItem())
                continue
            }
            let title = record["title"]?.text ?? ""
            let image = record["icon"].flatMap { MenuAnimation(rawValue: $0.text) }?.value
            let pick = record["id"] ?? .null
            let wraps = record["wrap"] != nil
            let item = ContextMenuItem(title, handler: pick == .null ? nil : { [weak self] in
                guard let self, self.adMenuClock.isCurrentAd(adId) else { return }
                _ = self.loomView?.handle(event, [pick])
            }, itemImage: image, removeTail: !wraps)
            if let sub = record["items"]?.asList, !sub.isEmpty {
                let submenu = ContextMenu(presentation: .current(darkPalette))
                fillAdMenu(submenu, items: sub, event: event, adId: adId)
                item.submenu = submenu
            }
            menu.addItem(item)
        }
    }

    private func adMenuDidOpen(_ token: UUID, adId: Int) {
        guard adMenuClock.isCurrentAd(adId) else { return }
        let now = Date().timeIntervalSince1970
        adMenuClock.open(token, adId: adId, at: now)
        publishAdClock(at: now, changes: ["adPausedAt": adMenuClock.pausedAt.map { .double($0) } ?? .null])
    }

    private func adMenuDidClose(_ token: UUID) {
        let now = Date().timeIntervalSince1970
        guard adMenuClock.close(token, at: now), let deadline = adMenuClock.deadline else { return }
        publishAdClock(at: now, changes: [
            "adDeadline": .double(deadline),
            "adPausedAt": .null,
        ])
    }

    private func publishAdClock(at now: Double, changes: [String: Value] = [:]) {
        adClockTimer?.invalidate()
        adClockTimer = nil
        let minDuration = changes["adMinDuration"]?.asDouble ?? snapshot["adMinDuration"]?.asDouble ?? 0
        if let delay = adMenuClock.nextUpdateDelay(at: now, minDuration: minDuration) {
            let timeout = max(0, now + delay - Date().timeIntervalSince1970)
            adClockTimer = SwiftSignalKit.Timer(timeout: timeout, repeat: false, completion: { [weak self] timer in
                guard let self, self.adClockTimer === timer else { return }
                self.publishAdClock(at: Date().timeIntervalSince1970)
            }, queue: .mainQueue())
            adClockTimer?.start()
        }
        var changes = changes
        changes["adClock"] = .double(now)
        set(changes)
    }

    private func reportActiveAd() {
        guard let message = adMessage, let adAttribute = message.adAttribute, let window = currentWindow() else { return }
        let context = self.context
        let arguments = self.adArguments
        _ = showModalProgress(signal: context.engine.messages.reportAdMessage(opaqueId: adAttribute.opaqueId, option: nil), for: window).startStandalone(next: { result in
            switch result {
            case .reported:
                showModalText(for: window, text: L.chatMessage.sponsoredReportAready)
            case .adsHidden:
                break
            case let .options(title, options):
                AppActions.perform(.featureShowSponsoredReport, context, (
                    window,
                    title,
                    L.chatMessage.sponsoredReportLearnMore,
                    L.chatMessage.sponsoredReport,
                    SponsoredReportPage(title: L.chatMessage.sponsoredReportOptionTitle, options: options.map { .init(text: $0.text, id: $0.option) }),
                    { report in
                        return context.engine.messages.reportAdMessage(opaqueId: adAttribute.opaqueId, option: report.id)
                            |> `catch` { _ in .single(.reported) }
                            |> deliverOnMainQueue
                            |> map { result -> SponsoredReportPage? in
                                switch result {
                                case let .options(_, options):
                                    return SponsoredReportPage(title: report.text, options: options.map { .init(text: $0.text, id: $0.option) })
                                case .reported:
                                    showModalText(for: window, text: L.chatMessage.sponsoredReportSuccess)
                                    arguments?.removeAd(message, false, false)
                                    return nil
                                case .adsHidden:
                                    return nil
                                }
                            }
                    }
                ))
            }
        }, error: { error in
            switch error {
            case .premiumRequired:
                AppActions.perform(.featureShowPremiumBoarding, context, (window, .noAds, true, nil, nil))
            case .generic:
                break
            }
        })
    }

    private func currentWindow() -> Window? {
        windowProvider?() ?? (loomView?.window as? Window)
    }

    private func set(_ values: [String: Value]) {
        for (key, value) in values {
            snapshot[key] = value
        }
        state.set(.record(snapshot))
    }

    private func anchor(_ id: String, call: LoomCall) -> Control? {
        guard let view = call.origin as? LoomView, let element = view.element(id: id) else { return nil }
        let control: Control
        if let current = anchors[id], current.superview === view {
            control = current
        } else {
            anchors[id]?.removeFromSuperview()
            control = Control(frame: .zero)
            control.userInteractionEnabled = false
            view.addSubview(control)
            anchors[id] = control
        }
        control.frame = view.rect(of: element)
        return control
    }

    static func spans(_ attributed: NSAttributedString) -> Value {
        var spans: [Value] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            let emoji = (attributes[TextInputAttributes.embedded] as? InlineStickerItem)?.customEmojiAttribute
            var span: [String: Value] = ["text": .string(emoji?.emoji ?? attributed.attributedSubstring(from: range).string)]
            if let emoji {
                span["emoji"] = .string(String(emoji.fileId))
            }
            if let font = attributes[.font] as? NSFont {
                let traits = NSFontManager.shared.traits(of: font)
                if traits.contains(.boldFontMask) {
                    span["weight"] = .string("semibold")
                }
                if traits.contains(.italicFontMask) {
                    span["italic"] = .bool(true)
                }
                if traits.contains(.fixedPitchFontMask) {
                    span["mono"] = .bool(true)
                }
            }
            if attributes[.link] != nil {
                span["color"] = .string("#20eeda")
            }
            if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 {
                span["strike"] = .bool(true)
            }
            if let underline = attributes[.underlineStyle] as? Int, underline != 0 {
                span["underline"] = .bool(true)
            }
            spans.append(.record(span))
        }
        return .list(spans)
    }
}
