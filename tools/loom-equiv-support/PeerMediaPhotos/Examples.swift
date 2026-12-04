import Foundation
import LoomCore
import LoomTelegram
@testable import PeerMediaPhotosFixture

func peerMediaPhotosExamples() -> [ScreenExample] {
    func photo(_ id: String, width: Int32 = 100, live: Bool = false, spoiler: Bool = false) -> Message {
        let image = TelegramMediaImage(representations: [.init(dimensions: .init(width: width, height: 100))], video: live ? true : nil)
        let message = Message(id, media: [image])
        message.isMediaSpoilered = spoiler
        return message
    }
    func movie(_ id: String, _ seconds: Double, animated: Bool = false, video: Bool = true) -> Message {
        Message(id, media: [TelegramMediaFile(isAnimated: animated, isVideo: video, videoDuration: seconds)])
    }
    let names = FixtureDomain.strings
    let pending = photo("processing")
    pending.pendingProcessingAttribute = true
    let protected = photo("protected", spoiler: true)
    protected.peers[1] = Peer(protected: true)
    let secret = photo("secret", live: true, spoiler: true)
    secret.containsSecretMedia = true
    let sensitive = photo("sensitive", spoiler: true)
    sensitive.sensitive = true
    let unknown = Message("unknown", media: [])
    unknown.forward = false
    unknown.delete = false
    let missingPreview = Message("missing preview", media: [TelegramMediaImage(representations: [])])
    let hls = Message("hls", media: [TelegramMediaFile(videoDuration: 3661.75, size: 12 * 1024 * 1024,
        variants: [250: nil, 420: 1024, 720: 1025, 1000: 1536, 1080: 1_048_576, 1440: 1_099_511_627_777, 2160: 1280])])
    let noSizes = Message("no sizes", media: [TelegramMediaFile(size: nil, variants: [480: nil])])
    func example(_ name: String, _ groups: [[Message]], loading: Bool = false, request: String = "", embedded: Bool = false,
                 tinted: Bool = false, selecting: Bool = false, premium: Bool = false, canAdjust: Bool = true, verify: Bool = false, calendarLocale: Locale? = nil) -> ScreenExample {
        let history = PeerMediaPhotosHistory()
        history.context.isPremium = premium
        history.isLoading = loading
        history.searchState.request = request
        history.isEmbeddedInProfile = embedded
        history.theme = tinted ? Colors(grayTextColor: "#abcdef80") : nil
        history.chatInteraction.presentation.isSelecting = selecting
        var entries: [MonthEntry] = []
        for (index, items) in groups.enumerated() {
            guard let first = items.first else { continue }
            let key = MonthIndex(id: first.id, timestamp: 1_735_689_660)
            if index == 1 { entries.append(.date(key)) }
            entries.append(.line(index, key, items, 0, index == 0 && items.count == 1 ? 2 : 0))
            history.chatInteraction.presentation.selectedIds.insert(first.id)
        }
        var events: [String: [Value]] = ["scrollEnd": [], "scrollTop": []]
        if case let .record(data) = history.snapshot(entries), case let .record(row)? = data["rows"]?.asList?.first,
           let item = row["items"]?.asList?.first {
            events["menu"] = [item]
        }
        return ScreenExample(name: name,
                             functions: ["peerMediaPhotos.sensitivity": .record(["enabled": false, "canAdjust": .bool(canAdjust), "needVerification": .bool(verify)])],
                             events: events, observedSlots: ["pending", "paintSelected"]) { observations in
            history.calendar(locale: calendarLocale ?? observations.environment.loomLocale, timeZone: observations.environment.loomTimeZone)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("peerMediaPhotos.state") { _, _, update in
                update(history.snapshot(entries))
                return {}
            }
            libraries.implementAction("ui.menu") { args, call in
                let items = args[1].asList?.compactMap { item -> LoomRecord? in
                    if case let .record(fields) = item { return fields }
                    return nil
                }
                guard let save = items?.first(where: { $0["icon"] == .string("menu_save_as") }) else { return }
                if case let .record(choice)? = save["items"]?.asList?.last, let id = choice["id"] {
                    call.send(args[0].text, [id])
                } else if let id = save["id"] {
                    call.send(args[0].text, [id])
                }
            }
            return libraries
        }
    }
    return [
        example("empty", []), example("loading", [], loading: true), example("search-loading", [], loading: true, request: names[3]),
        example("one", [[photo(names[2])]], request: " ", embedded: true),
        example("mixed-months", [[hls, photo(names[3], live: true), unknown], [movie("gif", 65, animated: true), movie("document", 0, video: false), missingPreview]], tinted: true),
        example("premium-quality-menu", [[hls]], premium: true),
        example("missing-quality-sizes", [[noSizes]], premium: true),
        example("original-only", [[Message("original", media: [TelegramMediaFile(size: 0, variants: [:])])]], premium: true),
        example("fractional-and-extreme-sizes", [[Message("big", media: [TelegramMediaFile(size: Int64.max, variants: [360: -1, 480: 1023, 720: 1152, 1080: 1_073_741_824])])]], premium: true),
        example("selected-empty", [], embedded: true, selecting: true),
        example("pending-save", [[pending]]), example("protected-save", [[protected]], embedded: true),
        example("no-actions", [[unknown]]),
        example("unavailable-preview", [[missingPreview]]),
        example("file-after-unsupported-attachment", [[Message("mixed attachments", media: ["other"] + hls.media)]]),
        example("rtl-month", [[photo(names[3])], [photo(names[2])]], calendarLocale: Locale(identifier: "ar_EG")),
        example("selected-spoilers", [[photo("wide", width: 180, spoiler: true), photo("square", spoiler: true)],
                                      [sensitive, secret, photo("live-spoiler", live: true, spoiler: true), protected]], embedded: true, selecting: true),
        example("standalone-spoiler", [[photo("hosted", spoiler: true), sensitive]], verify: true),
        example("sensitive-no-adjust", [[sensitive]], canAdjust: false),
        example("durations", [[movie("negative", -61.75), movie("zero", 0), movie("fraction", 65.99)],
                              [movie("hour", 3600), movie("over-cap", 1_000_000_001), movie("animation", 9, animated: true, video: false)], [movie("large", 8_000_000_000_000), movie("end", Double(Int.max).nextDown)]]),
    ]
}
