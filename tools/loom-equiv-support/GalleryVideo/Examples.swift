import AppKit
@testable import GalleryVideoFixture
import LoomCore

func galleryVideoExamples() -> [ScreenExample] {
    func example(_ name: String, rate: Double = 1, event: String = "about",
                 _ setup: @escaping (VideoFixture) -> Void) -> ScreenExample {
        ScreenExample(name: name, events: ["rewindForward": [], "rewindBackward": [], "adMenuPick": [.string(event)]]) { _ in
            FastSettings.playingVideoRate = rate
            let model = VideoFixture()
            model.initialize()
            setup(model)
            return model.source()
        }
    }

    var examples = [example("initial") { _ in }]
    let options: [(String, Double, Quality, [Int])] = [
        ("empty", 1.25, .quality(1080), []),
        ("auto", 0.5, .auto, [360]),
        ("below-midpoint", 1, .quality(599), [480, 720]),
        ("midpoint", 1.5, .quality(600), [360, 480, 720, 1080]),
        ("above-midpoint", 2.5, .quality(601), [480, 720]),
        ("unknown-quality", 1, .quality(-1), [720]),
    ]
    for (name, rate, preferred, available) in options {
        examples.append(example(name, rate: rate) { model in
            model.mediaPlayer?.quality = (preferred, available)
            model.refreshOptions()
        })
    }

    let previewImage = NSImage(size: CGSize(width: 1, height: 1), flipped: false) { _ in true }
    guard let image = previewImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        preconditionFailure("Missing fixture preview image")
    }
    func preview(_ name: String, fraction: Double = 0.5, size: CGSize = CGSize(width: 160.49, height: 90.5),
                 then update: @escaping (VideoFixture) -> Void = { _ in }) -> ScreenExample {
        example(name) { model in
            model.set(["duration": 3661, "timestamp": 90])
            model.hover(fraction)
            model.updatePreviewFrame(image, size: size)
            update(model)
        }
    }
    examples += [
        preview("negative-hover", fraction: -1, size: CGSize(width: 100.5, height: 50.49)),
        preview("half-second") { $0.set(["duration": 180]) },
        preview("past-end", fraction: 2),
        preview("zero-width", size: CGSize(width: 0.49, height: 1)),
        preview("hide-controls") {
            $0.setControlsHidden(true)
            $0.setControlsHidden(false)
        },
        preview("replacement") {
            $0.hidePreview()
            $0.updatePreviewFrame(image, size: CGSize(width: 100, height: 60))
        },
        preview("missing-image") { $0.updatePreviewFrame(nil, size: .zero) },
        preview("live-scrub") { $0.scrub([0.25, true]) },
    ]

    for (index, title) in FixtureDomain.strings.enumerated() {
        examples.append(example("sponsor-\(index)", event: ["report", "sponsorInfo", "additionalInfo", "remove"][index]) { model in
            let body = NSMutableAttributedString(string: title)
            if body.length > 1 {
                body.addAttribute(.link, value: "https://example.org", range: NSRange(location: 0, length: 1))
                body.addAttributes([.font: NSFont.boldSystemFont(ofSize: 13), .underlineStyle: 1], range: NSRange(location: 1, length: body.length - 1))
            }
            model.context = (index == 1, index == 2)
            let author = index == 0 ? nil : Author(id: PeerId(value: 9_007_199_254_740_993), displayTitle: title)
            model.setAd(message: Message(author: author, body: body, adAttribute: AdAttribute(sponsorInfo: title, additionalInfo: index > 1 ? title : nil)), arguments: nil)
            model.setViewportSize(CGSize(width: index == 2 ? 265 : 490, height: 360))
            if index == 2 { model.setPipMode(true) }
            if index == 3 { model.set(["adClock": 116]) }
        })
    }
    examples.append(example("custom-emoji-and-font-traits") { model in
        let body = NSMutableAttributedString(string: "x y")
        let emoji = InlineStickerItem(customEmojiAttribute: .init(emoji: "⭐", fileId: 9_007_199_254_740_997))
        body.addAttributes([TextInputAttributes.embedded: emoji, .strikethroughStyle: 1, .link: "ad"], range: NSRange(location: 0, length: 1))
        if let font = NSFont(name: "Menlo-BoldItalic", size: 13) {
            body.addAttribute(.font, value: font, range: NSRange(location: 0, length: body.length))
        }
        model.setAd(message: Message(author: nil, body: body, adAttribute: nil), arguments: nil)
    })
    examples.append(example("ad-removed") { model in
        model.setAd(message: Message(author: nil, body: NSAttributedString(string: "Ad"), adAttribute: nil), arguments: nil)
        model.setAd(message: nil, arguments: nil)
    })
    let player = VideoFixture()
    player.initialize()
    func capture(_ name: String) {
        let library = player.source()
        examples.append(ScreenExample(name: name) { _ in library })
    }
    player.setStatus(nil)
    capture("awaiting-stream")
    player.setStatus(MediaPlayerStatus(status: .playing))
    capture("playing")
    player.setStatus(MediaPlayerStatus(status: .buffering(false, true)))
    capture("buffering-before-delay")
    player.setIsStreamable(false)
    player.waitForIndicator()
    capture("buffering-sampled-before-streamability-change")
    player.setStatus(MediaPlayerStatus(status: .buffering(false, false)))
    capture("buffering-retains-last-sample")
    player.waitForIndicator()
    capture("buffering-offline")
    player.setStatus(nil)
    capture("no-offline-status")
    return examples
}
