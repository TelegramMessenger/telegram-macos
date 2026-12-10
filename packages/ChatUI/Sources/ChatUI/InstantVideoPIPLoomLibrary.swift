import AudioPlayerCore
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramMedia
import TGUIKit

enum InstantVideoPIPLoomLibrary {
    final class VideoView: NSView {
        let video: GIFPlayerView
        let ring = RadialProgressView(theme: RadialProgressTheme(backgroundColor: .clear, foregroundColor: NSColor.white.withAlphaComponent(0.8), lineWidth: 3), twist: false)

        init(_ video: GIFPlayerView) {
            self.video = video
            super.init(frame: NSMakeRect(0, 0, 200, 200))
            video.layer?.cornerRadius = 100
            ring.userInteractionEnabled = false
            addSubview(video)
            addSubview(ring)
            layoutContent()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            layoutContent()
        }

        override func layout() {
            super.layout()
            layoutContent()
        }

        private func layoutContent() {
            video.frame = bounds
            ring.frame = bounds
        }

        func apply(key: String) {
            let parts = key.split(separator: ":").map(String.init)
            guard parts.count == 5, parts[2] == "impossible", let progress = Float(parts[3]) else {
                ring.state = .None
                return
            }
            ring.state = .ImpossibleFetching(progress: progress, force: parts[4] == "true")
        }
    }

    final class VideoControl: LoomNativeControl {
        let view: NSView
        private let content: VideoView
        private var appliedKey = ""

        init(_ video: GIFPlayerView) {
            self.content = VideoView(video)
            self.view = content
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {
            let key = element.style.image
            guard key != appliedKey else { return }
            appliedKey = key
            content.apply(key: key)
        }
    }

    private static func playback(_ state: APState?) -> Value {
        switch state {
        case let .playing(_, _, progress)?:
            return .record(["phase": .string("playing"), "progress": .double(progress)])
        case let .paused(_, _, progress)?:
            return .record(["phase": .string("paused"), "progress": .double(progress)])
        case let .fetching(progress)?:
            return .record(["phase": .string("fetching"), "progress": .double(Double(progress))])
        case .waiting?:
            return .record(["phase": .string("waiting")])
        case .stoped?:
            return .record(["phase": .string("stopped")])
        case nil:
            return .null
        }
    }

    static func make(
        playback: @escaping (@escaping (APState?) -> Void) -> () -> Void,
        place: @escaping (NSPoint, Bool) -> Void,
        slideOut: @escaping (NSPoint, Bool) -> Void,
        fade: @escaping (CGFloat, Bool) -> Void,
        playOrPause: @escaping () -> Void,
        stop: @escaping () -> Void
    ) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.videoPip])
        libraries.implementSource("videoPip.ring") { _, _, update in
            playback { update(Self.playback($0)) }
        }
        libraries.implementAction("videoPip.place") { args, _ in
            guard args.count >= 3, let x = args[0].asDouble, let y = args[1].asDouble else { return }
            place(NSMakePoint(CGFloat(x), CGFloat(y)), args[2].isTruthy)
        }
        libraries.implementAction("videoPip.slideOut") { args, _ in
            guard args.count >= 3, let x = args[0].asDouble, let y = args[1].asDouble else { return }
            slideOut(NSMakePoint(CGFloat(x), CGFloat(y)), args[2].isTruthy)
        }
        libraries.implementAction("videoPip.fade") { args, _ in
            guard args.count >= 2, let opacity = args[0].asDouble else { return }
            fade(CGFloat(opacity), args[1].isTruthy)
        }
        libraries.implementAction("videoPip.playOrPause") { _, _ in
            DispatchQueue.main.async(execute: playOrPause)
        }
        libraries.implementAction("videoPip.stop") { _, _ in
            DispatchQueue.main.async(execute: stop)
        }
        return libraries
    }

    static func page(
        context: any AccountContextProtocol,
        video: GIFPlayerView,
        playback: @escaping (@escaping (APState?) -> Void) -> () -> Void,
        place: @escaping (NSPoint, Bool) -> Void,
        slideOut: @escaping (NSPoint, Bool) -> Void,
        fade: @escaping (CGFloat, Bool) -> Void,
        playOrPause: @escaping () -> Void,
        stop: @escaping () -> Void
    ) -> LoomScreenController? {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else {
            return nil
        }
        let control = VideoControl(video)
        return LoomScreens.make(
            .bundled(id: "chat.instant_video_pip", bundle: .module),
            environment: environment,
            account: context,
            libraries: make(playback: playback, place: place, slideOut: slideOut, fade: fade, playOrPause: playOrPause, stop: stop),
            media: { element, _ in
                element.style.image.hasPrefix("videoPip:video:") ? control : nil
            }
        ) as? LoomScreenController
    }
}
