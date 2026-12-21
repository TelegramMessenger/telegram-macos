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
import LoomAppKit; import FoundationUtils

final class GalleryVideoPlayback {
    private let context: any AccountContextProtocol
    private let avatars: any LoomPeerAvatarSource
    private var previewImage: CGImage?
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
    private var isStreamable: Bool = true
    private var viewportSize: NSSize = NSMakeSize(640, 360)
    private var lastControlsPanelRect: (rect: NSRect, viewport: NSSize)?
    private var pipWindowDragOrigin: NSPoint?
    private var isInOptionsMenu = false
    private var reports: [String: (Value) -> Void] = [:]
    private var adMenuToken: UUID?

    weak var loomView: LoomView?
    weak var mediaPlayer: (any UniversalVideoContentView)?
    var interactions: SVideoInteractions?
    var windowProvider: (() -> Window?)?
    var onStatusUpdated: ((MediaPlayerStatus) -> Void)?
    var onHideLivePreview: (() -> Void)?

    var isInMenu: Bool { isInOptionsMenu || adMenuClock.isOpen }
    private(set) var isScrubbing: Bool = false

    init(context: any AccountContextProtocol) {
        self.context = context
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: nil, placeholderFont: { _ in .avatar(13) })
        let rate = FastSettings.playingVideoRate
        let volumeIconWidth = Int(theme.icons[.videoPlayerVolume].backingSize.width)
        self.snapshot = [
            "status": .string("paused"),
            "bufferingWhilePlaying": .bool(false),
            "streamable": .bool(false),
            "timestamp": .double(0),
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
            "videoRate": .double(rate),
            "preferredQuality": .null,
            "previewFrame": .null,
            "previewFraction": .double(0),
            "previewDuration": .double(0),
            "ad": .null,
            "adDeadline": .double(0),
            "adPausedAt": .null,
            "adClock": .double(0),
            "adMinDuration": .double(15),
            "isPremium": .bool(context.isPremium),
            "premiumIsBlocked": .bool(context.premiumIsBlocked),
        ]
    }

    deinit {
        adMaxTimer?.invalidate()
        adClockTimer?.invalidate()
    }

    var initialState: Value { .record(snapshot) }

    func perform(_ value: Value) {
        guard case let .list(command) = value, let name = command.first?.asString else { return }
        let args = Array(command.dropFirst())
        switch name {
        case "playOrPause":
            interactions?.playOrPause()
            if snapshot["isPipMode"]?.isTruthy == true {
                onHideLivePreview?()
            }
        case "seek":
            guard let target = args.first?.asDouble else { return }
            if let status = currentStatus {
                let clamped = min(max(0, target), status.duration)
                let updated = status.withUpdatedTimestamp(clamped)
                onStatusUpdated?(updated)
                interactions?.rewind(clamped)
            } else {
                interactions?.rewind(max(0, target))
            }
        case "setVolume":
            guard let value = args.first?.asDouble else { return }
            interactions?.volume(Float(min(1, max(0, value))))
        case "scrubStart":
            isScrubbing = true
            set(["previewFrame": .null])
            interactions?.pause()
        case "scrub":
            guard args.count >= 2, let fraction = args[0].asDouble else { return }
            let live = args[1].isTruthy
            let clamped = min(1, max(0, fraction))
            let duration = currentStatus?.duration ?? snapshot["duration"]?.asDouble ?? 0
            if live {
                set(["previewFrame": .null])
                interactions?.pause()
            } else {
                set([
                    "previewFraction": .double(clamped),
                    "previewDuration": .double(duration),
                ])
                interactions?.play()
            }
            interactions?.scrobbling(duration * Double(Float(clamped)))
        case "scrubEnd":
            let live = args.first?.isTruthy == true
            if live {
                isScrubbing = false
                onHideLivePreview?()
            } else {
                set(["previewFrame": .null])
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
        case "optionsMenuShown":
            isInOptionsMenu = args.first?.isTruthy == true
        case "adMenuShown":
            if args.first?.isTruthy == true {
                adMenuDidOpen()
            } else {
                adMenuDidClose()
            }
        case "invokeAd":
            guard let message = adMessage else { return }
            adArguments?.invoke(message)
        case "showAdAbout":
            guard let window = currentWindow() else { return }
            AppActions.perform(.galleryShowAdAbout, context, window)
        case "hideAd":
            setAd(message: nil, arguments: nil)
        case "showPremiumNoAds":
            guard let window = currentWindow() else { return }
            AppActions.perform(.featureShowPremiumBoarding, context, (window, .noAds, true, nil, nil))
        case "nextAd":
            guard let message = adMessage else { return }
            if let arguments = adArguments {
                arguments.removeAd(message, false, false)
            } else {
                setAd(message: nil, arguments: nil)
            }
        case "movePipWindow":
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
        case "reportPage":
            guard args.count == 2, let generation = args[0].asInt, adMenuClock.isCurrentAd(generation) else { return }
            presentReport(args[1])
        case "reportOption":
            guard args.count == 2 else { return }
            reports.removeValue(forKey: args[0].text)?(args[1])
        default: break
        }
    }

    var isPipMode: Bool {
        snapshot["isPipMode"]?.isTruthy == true
    }

    func insideControls(in container: SVideoView, at point: NSPoint) -> Bool {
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
        viewportSize = size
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
            previewImage = nil
            patch["previewFrame"] = .null
        }
        set(patch)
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
        set(["isPipMode": .bool(isPipMode)])
        if isPipMode { stopCaptions() } else { restoreCaptions() }
    }

    func setStatus(_ status: MediaPlayerStatus?) {
        let oldValue = currentStatus
        currentStatus = status
        if captionFile != nil && captions == nil && (oldValue?.duration ?? 0) <= 0 && (status?.duration ?? 0) > 0 { restoreCaptions() }
        if let status {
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
                        playbackValue = LoomPlaybackClock.record(duration: status.duration, begin: status.generationTimestamp, offset: status.timestamp, speed: status.baseRate, seek: status.seekId)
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
            var patch: [String: Value] = [
                "status": .string(statusName),
                "streamable": .bool(isStreamable),
                "bufferingWhilePlaying": .bool(whilePlaying),
                "timestamp": .double(status.timestamp),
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
            set([
                "status": .null,
                "streamable": .bool(isStreamable),
                "bufferingWhilePlaying": .bool(false),
                "duration": .double(0),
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

    func updatePreviewFrame(_ image: CGImage, size: NSSize, quarterTurn: Bool) {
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

    func send(_ event: String) {
        _ = loomView?.handle(event)
    }

    private func optionsPatch() -> [String: Value] {
        let rate = FastSettings.playingVideoRate
        let quality = mediaPlayer?.videoQualityState()
        var patch: [String: Value] = [
            "videoRate": .double(rate),
            "preferredQuality": .null,
        ]
        if case let .quality(size)? = quality?.preferred {
            patch["preferredQuality"] = .int(size)
        }
        return patch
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
        let controller = VideoCaptionsController(engine: context.engine, file: file, duration: duration, requested: requested)
        captions = controller
        controller.clock = { [weak self] in
            guard let self, !self.isPipMode, let status = self.currentStatus else { return nil }
            let inset = Value.double(Double(self.captionInset?() ?? 0))
            if self.snapshot["captionInset"] != inset { self.set(["captionInset": inset]) }
            return (status, self.viewportSize.width)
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

    private static func reportPage(_ value: Value, title: String) -> SponsoredReportPage? {
        guard case let .record(page) = value, case let .list(options) = page["options"] else { return nil }
        return SponsoredReportPage(title: title, options: options.compactMap { option in
            guard case let .record(item) = option, let text = item["text"]?.asString,
                  let id = item["id"]?.asString, let bytes = Data(base64Encoded: id) else { return nil }
            return SponsoredReportOption(text: text, id: bytes)
        })
    }

    private func presentReport(_ value: Value) {
        guard let message = adMessage, let id = message.adAttribute?.opaqueId.base64EncodedString(), let window = currentWindow(),
              case let .record(fields) = value, let title = fields["title"]?.asString,
              let page = Self.reportPage(value, title: L.chatMessage.sponsoredReportOptionTitle) else { return }
        let arguments = adArguments
        AppActions.perform(.featureShowSponsoredReport, context, (
            window, title, L.chatMessage.sponsoredReportLearnMore, L.chatMessage.sponsoredReport, page,
            { [weak self] report in
                Signal<SponsoredReportPage?, NoError> { [weak self] subscriber in
                    guard let self, let view = self.loomView else { subscriber.putCompletion(); return EmptyDisposable }
                    let request = UUID().uuidString
                    self.reports[request] = { result in
                        if result == "reported" {
                            LoomAppUI.toast(L.chatMessage.sponsoredReportSuccess, for: window)
                            arguments?.removeAd(message, false, false)
                        }
                        subscriber.putNext(Self.reportPage(result, title: report.text))
                        subscriber.putCompletion()
                    }
                    _ = view.handle("reportOption", [.string(request), .string(id), .string(report.id.base64EncodedString())])
                    return ActionDisposable { [weak self] in
                        Queue.mainQueue().async { [weak self] in self?.reports.removeValue(forKey: request) }
                    }
                } |> runOn(.mainQueue())
            }
        ))
    }

    private func currentWindow() -> Window? {
        windowProvider?() ?? (loomView?.window as? Window)
    }

    private func set(_ values: [String: Value]) {
        for (key, value) in values {
            snapshot[key] = value
        }
        _ = loomView?.handle("playbackChanged", [initialState])
    }
}
