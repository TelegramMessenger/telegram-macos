import AppKit
import LoomCore
import LoomTelegram
import SwiftSignalKit

enum Quality {
    case auto
    case quality(Int)
}

final class Player {
    var quality: (preferred: Quality, available: [Int])?
    func videoQualityState() -> (preferred: Quality, available: [Int])? { quality }
}

enum FastSettings {
    static var playingVideoRate = 1.0
    static let volumeRate: Float = 0.8
}

struct PeerId {
    var value: Int64
    func toInt64() -> Int64 { value }
}

struct Author {
    var id: PeerId
    var displayTitle: String
}

struct AdAttribute {
    var minDisplayDuration: Int? = nil
    var maxDisplayDuration: Int? = nil
    var sponsorInfo: String?
    var additionalInfo: String?
}

struct Message {
    var author: Author?
    var body: NSAttributedString
    var adAttribute: AdAttribute?
}

final class SVideoAdsArguments {
    func markAsSeen(_ message: Message) {}
    func maybeNext(_ message: Message) {}
}

struct Avatars {
    func update(_ authors: [Author]) {}
}

enum TextInputAttributes {
    static let embedded = NSAttributedString.Key("embedded")
}

struct InlineStickerItem {
    struct Emoji {
        let emoji: String
        let fileId: Int64
    }
    let customEmojiAttribute: Emoji?
}

struct Images {
    func rateImageSize<T>(for rate: T) -> CGSize { CGSize(width: 30, height: 30) }
    func updatePreview(_ image: CGImage?) {}
}

struct Clocks {
    func update(timestamp: Double, duration: Double, font: NSFont) -> (elapsed: Value, duration: Value) {
        let empty: Value = ["width": 33, "spans": [["text": "--:--"]]]
        return (empty, empty)
    }
}

extension NSFont {
    static func medium(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
}

extension CGFloat {
    static let text = CGFloat(13)
}

extension NSAttributedString {
    static func initialize(string: String?, color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: string ?? "")
    }
}

enum TextSystem {
    static func shapeAttributedText(_ text: NSAttributedString, maxWidth: CGFloat, alignment: NSTextAlignment, lineLimit: Int) -> (size: CGSize, lines: Int)? {
        text.length == 0 ? nil : (CGSize(width: maxWidth, height: 15.25), 1)
    }
}

func qualityAsset(named name: String) -> NSImage? {
    switch name {
    case "Icon_VideoSettings_Auto": return NSImage(size: CGSize(width: 29, height: 28))
    case "Icon_VideoSettings_HD": return NSImage(size: CGSize(width: 31, height: 30))
    default: return nil
    }
}

struct Interactions {
    func pause() {}
    func play() {}
    func scrobbling(_ time: Double?) {}
}

struct MediaPlayerStatus: Equatable {
    enum Phase: Equatable {
        case playing
        case paused
        case buffering(Bool, Bool)
    }
    var status: Phase
    var duration = 180.0
    var timestamp = 45.0
    var generationTimestamp = 1.0
    var seekId = 1
    var baseRate = 1.0
    var volume: Float = 0.75
}

final class VideoFixture {
    var snapshot: [String: Value] = [:]
    let clocks = Clocks()
    let images = Images()
    let avatars = Avatars()
    var context = (isPremium: false, premiumIsBlocked: false)
    var mediaPlayer: Player? = Player()
    var interactions: Interactions?
    var currentStatus: MediaPlayerStatus?
    var isStreamable = true
    let bufferingIndicatorPromise = Promise<IndicatorSample>()
    let bufferingIndicatorDisposable = MetaDisposable()
    var revision = 0
    var isScrubbing = false
    var onHideLivePreview: (() -> Void)?
    var previewSeq = 0
    var adMessage: Message?
    var adArguments: SVideoAdsArguments?
    var adMaxTimer: SwiftSignalKit.Timer?
    var adMenuClock = GallerySponsorMenuClock()
    var viewportSize = CGSize(width: 640, height: 360)

    deinit {
        adMaxTimer?.invalidate()
        bufferingIndicatorDisposable.dispose()
    }

    func set(_ patch: [String: Value]) {
        revision += 1
        snapshot.merge(patch) { _, next in next }
    }
    func publishAdClock(at now: Double, changes: [String: Value]) {
        set(changes)
        set(["adClock": .double(now)])
    }
    func makeAdAttributedText(_ message: Message) -> NSAttributedString { message.body }

    static func measureAdBodyHeight(_ body: NSAttributedString, width: CGFloat) -> CGFloat {
        body.length == 0 ? 0 : ceil(CGFloat(body.length) * 8 / width) * 14.125
    }

    func waitForIndicator() {
        let initialRevision = revision
        let deadline = Date().addingTimeInterval(5)
        while initialRevision == revision && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(revision > initialRevision, "The delayed buffering sample did not arrive")
    }

    func hover(_ fraction: Double) {
        scrub([.double(fraction), false])
    }

    func source() -> LoomLibraries {
        let result = LoomLibraries([LoomTelegramLibraries.galleryVideo])
        result.implementSource("galleryVideo.state") { [snapshot] _, _, update in
            update(.record(snapshot))
            return {}
        }
        return result
    }
}
