import OnDeviceSpeech
import InAppSettings
import InputDataUI
import FeatureNavigation
import LoomApp
import LoomTelegram
import LoomUI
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
    private lazy var avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(13) })
    private var pictures: [String: LoomPixelImage?] = [:]
    private(set) lazy var images = LoomChainedImageSource(.prefix("galleryVideo:"), fallback: avatars) { [weak self] name, _, _, _, update in
        update(self?.pictures[String(name.split(separator: ":")[1])] ?? nil, false)
        return nil
    }
    private var snapshot: [String: Value]
    private var adMessage: EngineRawMessage?
    private var adArguments: SVideoAdsArguments?
    var captionInset: (() -> CGFloat)?
    private var captionFile: FileMediaReference?
    private var captions: VideoCaptionSession?
    private var previewSeq: Int = 0
    private var currentStatus: MediaPlayerStatus?
    private var continuing = false, deferredTime = false
    var viewportSize = CGSize(width: 640, height: 360) {
        didSet { if viewportSize != oldValue { refreshCaptions() } }
    }
    private var lastControlsPanelRect: (rect: NSRect, viewport: NSSize)?
    private let adReport = MetaDisposable()

    weak var page: (any LoomPageView)?
    weak var mediaPlayer: (any UniversalVideoContentView)?
    var interactions: SVideoInteractions?
    var windowProvider: (() -> PlatformWindow?)?

    private(set) var isScrubbing: Bool = false

    init(context: any AccountContextProtocol) {
        self.context = context
        let rate = DeviceSettings.playingVideoRate
        self.snapshot = [
            "baseRate": .double(rate), "videoRate": .double(rate), "volume": .double(Double(DeviceSettings.volumeRate)),
            "volumeIconWidth": .int(Int(theme.icons[.videoPlayerVolume].backingSize.width)),
            "isPremium": .bool(context.isPremium), "premiumIsBlocked": .bool(context.premiumIsBlocked)
        ]
    }

    deinit { adReport.dispose() }

    func attach(_ view: (any LoomPageView)?) {
        page = view
        view?.dispatch("playbackChanged", [.record(snapshot)])
    }

    func perform(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "playOrPause":
            interactions?.playOrPause()
            if isPipMode { hidePreview("scrubFrame") }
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
                hidePreview("scrubFrame")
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
            closePipVideo()
        case "undoCaptions":
            enableCaptions(false)
        case "toggleCaptions":
            enableCaptions(captions == nil)
        case "captionSettings":
            closeGalleryViewer(false)
            LoomScreens.open("settings.transcription", context: context, presentation: .push, navigation: context.bindings.rootNavigation())
        case "menu":
            guard args.count == 2, let view = page, let anchor = view.popoverAnchor(id: args[1].text, slot: args[1].text),
                  let event = GalleryMenuPresentation.event(at: anchor) else { return }
            let handler = args[0].text
            let options = handler == "optionsMenu" ? [optionsMenuState()] : []
            GalleryMenuPresentation.run(in: view, options: .init(event: event, anchor: anchor)) {
                view.dispatch(handler, options)
            }
        case "setRate":
            guard let rate = args.first?.asDouble, rate.isFinite else { return }
            interactions?.setBaseRate(CGFloat(rate))
            refreshOptions()
        case "setQuality":
            let quality = args.first?.asInt.map(UniversalVideoContentVideoQuality.quality) ?? .auto
            DeviceSettings.videoQuality = quality
            mediaPlayer?.setVideoQuality(quality)
            refreshOptions()
        case "controlsIdle": interactions?.controlsIdle()
        case "hideCursor": interactions?.hideCursor()
        case "hidePreview": hidePreview()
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
                arguments.removeAd(message)
            } else {
                setAd(message: nil, arguments: nil)
            }
        case "movePipWindow":
            guard args.count == 2, let x = args[0].asDouble, let y = args[1].asDouble, let view = page, let window = view.window else { return }
            let grip = view.convert(CGPoint(x: x, y: y), to: nil), pointer = window.mouseLocationOutsideOfEventStream
            window.setFrameOrigin(window.convertPoint(toScreen: CGPoint(x: pointer.x - grip.x, y: pointer.y - grip.y)))
        case "reportAd":
            guard let message = adMessage, let id = message.adAttribute?.opaqueId, let view = page?.pageSession else { return }
            let arguments = adArguments
            let report = AppActions.perform(.featureReportAd, context, ({ [weak self] in self?.currentWindow() }, id, { arguments?.removeAd(message) })) ?? .complete()
            view.publish("reportingAd", .bool(true))
            adReport.set((report |> afterDisposed { [weak view] in view?.publish("reportingAd", .bool(false)) }).start())
        default: break
        }
    }

    var isPipMode: Bool { snapshot["isPipMode"]?.isTruthy == true }

    func insideControls(in container: SVideoView, at point: NSPoint) -> Bool {
        let controlsHidden = page?.value(of: "controlsHidden") != false
        if isPipMode { return !controlsHidden && NSPointInRect(point, container.bounds) }
        guard let page else { return false }
        let local = page.convert(point, from: container)
        for id in ["undoVideoCaptions", "adCard"] {
            if page.pageRect(id: id)?.contains(local) == true { return true }
        }
        if !controlsHidden, let rect = page.pageRect(id: "controlsPanel") {
            lastControlsPanelRect = (rect, page.bounds.size)
            return rect.contains(local)
        }
        guard let cached = lastControlsPanelRect, cached.viewport == page.bounds.size else { return false }
        return cached.rect.contains(local)
    }

    enum StyleFlag: String { case isPip, isFullscreen }

    func setStyle(_ flag: StyleFlag, enabled: Bool) {
        guard snapshot[flag.rawValue] != .bool(enabled) else { return }
        set([flag.rawValue: .bool(enabled)])
        guard flag == .isPip else { return }
        if enabled { stopCaptions() } else { restoreCaptions() }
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
        let wasContinuing = continuing
        continuing = status.status == .playing && previous?.status == .playing && status.seekId == previous?.seekId
            && status.baseRate == previous?.baseRate && status.volume == previous?.volume && status.duration == previous?.duration
            && status.timestamp >= (previous?.timestamp ?? 0) && status.timestamp < status.duration
            && status.generationTimestamp > 0 && (previous?.generationTimestamp ?? 0) > 0
        if wasContinuing, continuing, page?.value(of: "controlsHidden") == true, page?.value(of: "seekTarget") == .null {
            deferredTime = true
            return
        }
        show(status)
    }

    private func show(_ status: MediaPlayerStatus) {
        deferredTime = false
        page?.dispatch("playerSample", [PlayerSample(status).loomValue, .record(optionsPatch())])
    }

    func setBufferingStatus(_ bufferingStatus: (RangeSet<Int64>, Int64)?) {
        guard bufferingStatus?.1 != 0 else { return }
        let ranges = bufferingStatus.map { ranges, size in
            ranges.ranges.map { Value.list([.double(Double($0.lowerBound) / Double(size)), .double(Double($0.upperBound) / Double(size))]) }
        }
        set(["bufferingRanges": .list(ranges ?? [])])
    }

    func refreshOptions() { set(optionsPatch()) }

    func updatePreviewFrame(_ image: LoomPixelImage?, size: NSSize, quarterTurn: Bool, place: String) {
        guard image != nil || pictures[place] == nil else { return }
        pictures.updateValue(image, forKey: place)
        previewSeq += 1
        set([place: .record([
            "sequence": image == nil ? .null : .int(previewSeq), "quarterTurn": .bool(quarterTurn),
            "width": .double(size.width), "height": .double(size.height)
        ])])
    }

    func hidePreview(_ place: String = "previewFrame") {
        guard pictures.removeValue(forKey: place) != nil else { return }
        set([place: .null])
    }

    func setAd(message: EngineRawMessage?, arguments: SVideoAdsArguments?) {
        adReport.set(nil)
        adMessage = message
        adArguments = arguments
        guard let message else {
            page?.dispatch("adChanged", [.null])
            return
        }
        if let author = message.author {
            avatars.update([author])
        }
        let ad = message.adAttribute
        set(["isPremium": .bool(context.isPremium), "premiumIsBlocked": .bool(context.premiumIsBlocked)])
        page?.dispatch("adChanged", [.record([
            "id": ad.map { .string($0.opaqueId.base64EncodedString()) } ?? .null,
            "authorId": message.author.map { .int(Int($0.id.toInt64())) } ?? .null,
            "title": message.author.map { .string($0.displayTitle) } ?? .null,
            "text": .string(message.text),
            "entities": LoomInputRichText.displayRecords(message.entities),
            "sponsorInfo": ad?.sponsorInfo.map(Value.string) ?? .null,
            "additionalInfo": ad?.additionalInfo.map(Value.string) ?? .null,
        ]), .double(Date().timeIntervalSince1970), .int(Int(ad?.minDisplayDuration ?? 15)), .int(Int(ad?.maxDisplayDuration ?? 30))])
        arguments?.markAsSeen(message)
    }

    func send(_ event: String, _ argument: Value = .null) {
        page?.dispatch(event, [argument])
        if deferredTime, let currentStatus, page?.value(of: "controlsHidden") == false { show(currentStatus) }
    }

    private func optionsPatch() -> [String: Value] {
        var preferred: Value = .null
        if case let .quality(size)? = mediaPlayer?.videoQualityState()?.preferred { preferred = .int(size) }
        return ["videoRate": .double(DeviceSettings.playingVideoRate), "preferredQuality": preferred]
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
        return .record(["rate": .double(DeviceSettings.playingVideoRate), "quality": quality, "captionsOffered": .bool(captionDuration != nil), "captionsEnabled": .bool(captions != nil)])
    }

    private func currentWindow() -> PlatformWindow? { windowProvider?() ?? page?.hostWindow }

    func set(_ values: [String: Value]) {
        snapshot.merge(values) { _, value in value }
        page?.dispatch("playbackChanged", [.record(values)])
    }
}
