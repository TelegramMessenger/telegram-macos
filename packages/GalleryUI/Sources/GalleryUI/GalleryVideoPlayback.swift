import OnDeviceSpeech
import InAppSettings
import InputDataUI
import FeatureNavigation
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import RangeSet
import SwiftSignalKit
import TelegramCore
import TelegramContext
import MediaPlayerCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import Foundation; import PlatformServices; import LoomSignalBridge; import FoundationUtils

struct PlayerSample: LoomEncodableRecord {
    let status: String
    let bufferingWhilePlaying: Bool
    let timestamp, duration, generationTimestamp, baseRate, volume: Double
    let seekId: Int

    init(_ sample: MediaPlayerStatus) {
        switch sample.status {
        case .playing: (status, bufferingWhilePlaying) = ("playing", false)
        case .paused: (status, bufferingWhilePlaying) = ("paused", false)
        case let .buffering(_, playing): (status, bufferingWhilePlaying) = ("buffering", playing)
        }
        (timestamp, duration, generationTimestamp) = (sample.timestamp, sample.duration, sample.generationTimestamp)
        (baseRate, volume, seekId) = (sample.baseRate, Double(sample.volume), sample.seekId)
    }
}

final class GalleryVideoPlayback {
    private let context: any AccountContextProtocol
    private let avatars: any LoomPeerAvatarSource
    private var previewImage: LoomPixelImage?
    private(set) lazy var images = LoomChainedImageSource(.prefix("galleryVideo:preview:"), fallback: avatars) { [weak self] _, _, _, _, update in
        update(self?.previewImage, false)
        return nil
    }
    private var snapshot: [String: Value]
    private var adMaxTimer: SwiftSignalKit.Timer?
    private var adClockTimer: SwiftSignalKit.Timer?
    private var adMessage: Message?
    private var adArguments: SVideoAdsArguments?
    private var adMenuClock = GallerySponsorMenuClock()
    var captionInset: (() -> CGFloat)?
    private var captionFile: FileMediaReference?
    private var captions: VideoCaptionSession?
    private var previewSeq: Int = 0
    private var currentStatus: MediaPlayerStatus?
    private var viewportSize: NSSize = NSMakeSize(640, 360)
    private var lastControlsPanelRect: (rect: NSRect, viewport: NSSize)?
    private var pipWindowDragOrigin: NSPoint?
    private let adReport = MetaDisposable()
    private var adMenuToken: UUID?

    weak var loomView: LoomView?
    weak var mediaPlayer: (any UniversalVideoContentView)?
    var interactions: SVideoInteractions?
    var windowProvider: (() -> PlatformWindow?)?
    var onHideLivePreview: (() -> Void)?

    private(set) var isScrubbing: Bool = false

    init(context: any AccountContextProtocol) {
        self.context = context
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(13) })
        let rate = FastSettings.playingVideoRate
        self.snapshot = [
            "baseRate": .double(rate), "videoRate": .double(rate), "volume": .double(Double(FastSettings.volumeRate)),
            "volumeIconWidth": .int(Int(theme.icons[.videoPlayerVolume].backingSize.width)),
            "isPremium": .bool(context.isPremium), "premiumIsBlocked": .bool(context.premiumIsBlocked)
        ]
    }

    deinit {
        adMaxTimer?.invalidate()
        adClockTimer?.invalidate()
        adReport.dispose()
    }

    func attach(_ view: LoomView?) {
        loomView = view
        view?.handle("playbackChanged", [.record(snapshot)])
    }

    func perform(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "playOrPause":
            interactions?.playOrPause()
            if isPipMode { onHideLivePreview?() }
        case "seek":
            if let target = args.first?.asDouble { interactions?.rewind(target) }
        case "setVolume":
            guard let value = args.first?.asDouble else { return }
            interactions?.volume(Float(min(1, max(0, value))))
        case "scrubStart":
            isScrubbing = true
            hidePreview()
            interactions?.pause()
        case "scrub":
            guard args.count == 2, let seconds = args[0].asDouble else { return }
            if args[1].isTruthy {
                hidePreview()
                interactions?.pause()
            } else {
                interactions?.play()
            }
            interactions?.scrobbling(seconds)
        case "scrubEnd":
            let live = args.first?.isTruthy == true
            if live {
                isScrubbing = false
                onHideLivePreview?()
            } else {
                hidePreview()
            }
            interactions?.scrobbling(nil)
            if live {
                interactions?.play()
            }
        case "toggleFullscreen":
            interactions?.toggleFullScreen()
        case "togglePip":
            interactions?.togglePictureInPicture()
        case "closePip":
            interactions?.closePictureInPicture()
        case "undoCaptions":
            enableCaptions(false)
        case "toggleCaptions":
            enableCaptions(captions == nil)
        case "captionSettings":
            closeGalleryViewer(false)
            LoomScreens.open("settings.transcription", context: context, presentation: .push, navigation: context.bindings.rootNavigation())
        case "menu":
            guard args.count == 2, let view = loomView, let anchor = view.popoverAnchor(id: args[1].text, slot: args[1].text),
                  let event = GalleryMenuPresentation.event(at: anchor) else { return }
            let handler = args[0].text
            let options = handler == "optionsMenu" ? [optionsMenuState()] : []
            GalleryMenuPresentation.run(in: view, event: event, anchor: anchor) {
                _ = view.handle(handler, options)
            }
        case "setRate":
            guard let rate = args.first?.asDouble, rate.isFinite else { return }
            interactions?.setBaseRate(CGFloat(rate))
            refreshOptions()
        case "setQuality":
            let quality = args.first?.asInt.map(UniversalVideoContentVideoQuality.quality) ?? .auto
            FastSettings.videoQuality = quality
            mediaPlayer?.setVideoQuality(quality)
            refreshOptions()
        case "controlsIdle": interactions?.controlsIdle()
        case "hideCursor": interactions?.hideCursor()
        case "hidePreview": hidePreview()
        case "adMenuShown":
            if args.first?.isTruthy == true { adMenuDidOpen() } else { adMenuDidClose() }
        case "invokeAd":
            guard let message = adMessage else { return }
            adArguments?.invoke(message)
        case "showAdAbout":
            guard let window = currentWindow() else { return }
            LoomScreens.present("monetization.fragment_ads_info", context: context, state: ["searchAd": true], window: window)
        case "hideAd":
            setAd(message: nil, arguments: nil)
        case "showPremiumNoAds":
            guard let window = currentWindow() else { return }
            context.showPremium(.no_ads, features: true, in: window)
        case "nextAd":
            guard let message = adMessage else { return }
            if let arguments = adArguments {
                arguments.removeAd(message, false, false)
            } else {
                setAd(message: nil, arguments: nil)
            }
        case "movePipWindow":
            guard args.count >= 3, let dx = args[0].asDouble, let dy = args[1].asDouble else { return }
            guard let window = loomView?.window else { return }
            let origin = pipWindowDragOrigin ?? window.frame.origin
            window.setFrameOrigin(NSPoint(x: origin.x + CGFloat(dx), y: origin.y - CGFloat(dy)))
            pipWindowDragOrigin = args[2].isTruthy ? nil : origin
        case "reportAd":
            guard let message = adMessage, let id = message.adAttribute?.opaqueId, let view = loomView else { return }
            let arguments = adArguments
            let report = AppActions.perform(.featureReportAd, context, ({ [weak self] in self?.currentWindow() }, id, { arguments?.removeAd(message, false, false) })) ?? .complete()
            view.publish("reportingAd", .bool(true))
            adReport.set((report |> afterDisposed { [weak view] in view?.publish("reportingAd", .bool(false)) }).start())
        default: break
        }
    }

    var isPipMode: Bool {
        snapshot["isPipMode"]?.isTruthy == true
    }

    func insideControls(in container: SVideoView, at point: NSPoint) -> Bool {
        if isScrubbing { return true }
        let controlsHidden = loomView?.runtime.value(of: "controlsHidden") != false
        if isPipMode { return !controlsHidden && NSPointInRect(point, container.bounds) }
        guard let loomView else { return false }
        let local = loomView.convert(point, from: container)
        if let undo = loomView.element(id: "undoVideoCaptions"), loomView.rect(of: undo).contains(local) {
            return true
        }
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
        guard viewportSize != size else { return }
        viewportSize = size
        refreshCaptions()
    }

    func setIsStreamable(_ value: Bool) {
        set(["streamable": .bool(value)])
    }

    func setIsControlsLimited(_ value: Bool) {
        set(["isControlsLimited": .bool(value)])
    }

    enum StyleFlag: String {
        case isPip, isFullscreen
    }

    func setStyle(_ flag: StyleFlag, enabled: Bool) {
        let key = flag.rawValue
        let value: Value = .bool(enabled)
        if snapshot[key] != value {
            set([key: value])
            if flag == .isPip {
                if enabled { stopCaptions() } else { restoreCaptions() }
            }
        }
    }

    func setPipMode(_ isPipMode: Bool) {
        set(["isPipMode": .bool(isPipMode), "isCarriedBySystem": .bool((windowProvider?() as? PlatformAuxiliaryWindow)?.isManagedBySystem == true)])
        if isPipMode { stopCaptions() } else { restoreCaptions() }
    }

    func setStatus(_ status: MediaPlayerStatus) {
        let previous = currentStatus
        currentStatus = status
        if captionFile != nil && captions == nil && (previous?.duration ?? 0) <= 0 && status.duration > 0 { restoreCaptions() }
        if status.status != previous?.status || status.status != .playing && status.timestamp != previous?.timestamp { refreshCaptions() }
        _ = loomView?.handle("playerSample", [PlayerSample(status).loomValue, .record(optionsPatch())])
    }

    func setBufferingStatus(_ bufferingStatus: (RangeSet<Int64>, Int64)?) {
        guard bufferingStatus?.1 != 0 else { return }
        let ranges = bufferingStatus.map { ranges, size in
            ranges.ranges.map { Value.list([.double(Double($0.lowerBound) / Double(size)), .double(Double($0.upperBound) / Double(size))]) }
        }
        set(["bufferingRanges": .list(ranges ?? [])])
    }

    func refreshOptions() {
        set(optionsPatch())
    }

    func updatePreviewFrame(_ image: LoomPixelImage, size: NSSize, quarterTurn: Bool) {
        previewImage = image
        previewSeq += 1
        set(["previewFrame": .record([
            "sequence": .int(previewSeq),
            "quarterTurn": .bool(quarterTurn),
            "width": .double(size.width),
            "height": .double(size.height),
        ])])
    }

    func hidePreview() {
        previewImage = nil
        set(["previewFrame": .null])
    }

    func setAd(message: Message?, arguments: SVideoAdsArguments?) {
        adMaxTimer?.invalidate()
        adMaxTimer = nil
        adReport.set(nil)
        adMessage = message
        adArguments = arguments
        guard let message else {
            adMenuClock.replaceAd(deadline: nil)
            publishAdClock(at: Date().timeIntervalSince1970, changes: [
                "ad": .null,
                "adPausedAt": .null,
            ])
            return
        }
        if let author = message.author {
            avatars.update([author])
        }
        let minDuration = Double(message.adAttribute?.minDisplayDuration ?? 15)
        let now = Date().timeIntervalSince1970
        let deadline = now + minDuration
        adMenuClock.replaceAd(deadline: deadline)
        publishAdClock(at: now, changes: [
            "ad": .record([
                "generation": .int(adMenuClock.adId),
                "id": message.adAttribute.map { .string($0.opaqueId.base64EncodedString()) } ?? .null,
                "authorId": message.author.map { .int(Int($0.id.toInt64())) } ?? .null,
                "title": message.author.map { .string($0.displayTitle) } ?? .null,
                "text": .string(message.text),
                "entities": LoomInputRichText.displayRecords(message.entities),
                "sponsorInfo": message.adAttribute?.sponsorInfo.map(Value.string) ?? .null,
                "additionalInfo": message.adAttribute?.additionalInfo.map(Value.string) ?? .null,
            ]),
            "adDeadline": .double(deadline),
            "adPausedAt": .null,
            "adMinDuration": .double(minDuration),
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

    func send(_ event: String, _ argument: Value = .null) {
        _ = loomView?.handle(event, [argument])
    }

    private func optionsPatch() -> [String: Value] {
        var preferred: Value = .null
        if case let .quality(size)? = mediaPlayer?.videoQualityState()?.preferred { preferred = .int(size) }
        return ["videoRate": .double(FastSettings.playingVideoRate), "preferredQuality": preferred]
    }

    func setCaptionSource(_ file: FileMediaReference?) {
        stopCaptions()
        captionFile = file
        restoreCaptions()
    }

    private var captionDuration: Double? {
        guard #available(macOS 10.15, *), !isPipMode, snapshot["isPip"]?.isTruthy != true, let file = captionFile?.media, file.isVideo, !file.isAnimated,
              file.size != nil, SpeechModels.shared.isAvailable else { return nil }
        if let gate = context.appConfiguration.data?["speech_to_text"] {
            if let name = gate as? String {
                guard name == "enabled" || (name == "premium" && context.isPremium) else { return nil }
            } else if (gate as? NSNumber)?.boolValue != true { return nil }
        }
        let declared = Double(file.duration ?? 0)
        let duration = declared > 0 ? declared : currentStatus?.duration ?? 0
        return duration.isFinite && duration > 0 && duration < 1e9 ? duration : nil
    }

    func refreshCaptions() { captions?.update() }

    private func stopCaptions() {
        captions = nil
        set(["captionFrame": .null, "captionDownloading": .bool(false), "captionInset": .int(0)])
    }

    private func enableCaptions(_ enabled: Bool) {
        SpeechModels.shared.setVideoCaptions(enabled)
        stopCaptions()
        if enabled { restoreCaptions(requested: true) }
    }

    private func restoreCaptions(requested: Bool = false) {
        guard #available(macOS 10.15, *), captions == nil, let file = captionFile, let duration = captionDuration,
              requested || SpeechModels.shared.videoCaptions else { return }
        let controller = VideoCaptionsSession(engine: context.engine, file: file, duration: duration, requested: requested)
        captions = controller
        controller.clock = { [weak self] in
            guard let self, !self.isPipMode, let status = self.currentStatus else { return nil }
            let inset = Value.double(Double(self.captionInset?() ?? 0))
            if self.snapshot["captionInset"] != inset { self.set(["captionInset": inset]) }
            return VideoCaptionsClock(timestamp: status.timestamp, generationTimestamp: status.generationTimestamp, rate: Double(status.baseRate),
                                      isPlaying: status.status == .playing, width: self.viewportSize.width)
        }
        controller.display = { [weak self] cue in
            let frame: Value = cue.map {
                .record(["text": .string($0.text), "width": .double($0.width), "x": .double($0.x),
                         "wordWidth": .double($0.wordWidth), "size": .double($0.fontSize)])
            } ?? .null
            self?.set(["captionFrame": frame])
        }
        controller.notify = { [weak self] event in
            guard let self else { return }
            let downloading = Value.bool(event == "downloading")
            if self.snapshot["captionDownloading"] != downloading { self.set(["captionDownloading": downloading]) }
            if !event.isEmpty && event != "downloading" { self.send("caption_" + event) }
        }
        controller.start()
    }

    private func optionsMenuState() -> Value {
        let quality: Value = mediaPlayer?.videoQualityState().map { state in
            let preferred: Value
            if case let .quality(size) = state.preferred { preferred = .int(size) } else { preferred = .null }
            return .record(["available": .list(state.available.map(Value.int)), "preferred": preferred])
        } ?? .null
        return .record(["rate": .double(FastSettings.playingVideoRate), "quality": quality, "captionsOffered": .bool(captionDuration != nil), "captionsEnabled": .bool(captions != nil)])
    }

    private func adMenuDidOpen() {
        let adId = adMenuClock.adId
        guard adMenuClock.isCurrentAd(adId) else { return }
        let token = UUID()
        adMenuToken = token
        let now = Date().timeIntervalSince1970
        adMenuClock.open(token, adId: adId, at: now)
        publishAdClock(at: now, changes: ["adPausedAt": adMenuClock.pausedAt.map { .double($0) } ?? .null])
    }

    private func adMenuDidClose() {
        guard let token = adMenuToken else { return }
        adMenuToken = nil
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
        let minDuration = changes["adMinDuration"]?.asDouble ?? snapshot["adMinDuration"]?.asDouble ?? 15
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

    private func currentWindow() -> PlatformWindow? {
        windowProvider?() ?? loomView?.hostWindow
    }

    private func set(_ values: [String: Value]) {
        for (key, value) in values {
            snapshot[key] = value
        }
        _ = loomView?.handle("playbackChanged", [.record(values)])
    }
}
