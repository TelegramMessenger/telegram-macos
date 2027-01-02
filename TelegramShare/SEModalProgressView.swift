import Cocoa
import LoomUI
import TelegramThemeShare
import LottiePlayer
import SwiftSignalKit

final class ShareLottieView: LottiePlayerView {
    private let started = MetaDisposable()

    func play(_ animation: LottieAnimation) {
        set(animation)
        layer?.contentsGravity = .resizeAspect
        layer?.contents = theme.icons[.chatEntertainmentSticker]
        started.set((state |> filter { ![.initializing, .failed].contains($0) } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in self?.layer?.contents = nil }))
    }
}

final class ShareUploadAnimationControl: LoomHostedControl {
    private static let size = CGSize(width: 150, height: 150)
    private let animationView: ShareLottieView

    init() {
        let animationView = ShareLottieView(frame: CGRect(origin: .zero, size: Self.size))
        self.animationView = animationView
        super.init(animationView, opacity: true)
    }

    func start(bundle: Bundle) {
        play("duck_uploads", policy: .loop, bundle: bundle)
    }

    func complete(bundle: Bundle) {
        play("duck_upload_complete", policy: .toEnd(from: animationView.currentFrame ?? 0), bundle: bundle)
    }

    func play(_ name: String, policy: LottiePlayPolicy, bundle: Bundle) {
        guard let url = bundle.url(forResource: name, withExtension: "tgs"),
              let data = try? Data(contentsOf: url) else {
            return
        }
        animationView.play(LottieAnimation(compressed: data, key: .init(key: .bundle(name), size: Self.size), cachePurpose: .none, playPolicy: policy))
    }
}

final class ShareUploadProgress {
    private static let bundle = Bundle(for: ShareUploadProgress.self)
    private static let document = ShareExtensionDocumentLoader.bundled("share.extension.progress", in: bundle)

    private let animation = ShareUploadAnimationControl()
    let view: (any LoomPageView)?
    var cancelImpl: (() -> Void)?

    init(frame: CGRect) {
        guard let document = Self.document else {
            view = nil
            return
        }
        let animation = self.animation
        let loomView = LoomPlatformView.openPage(id: "share.extension.progress",
            document: document,
            context: shareExtensionLoomContext(theme),
            initialState: ["smoothText": .bool(ShareExtensionDocumentLoader.shareSmoothText)],
            frame: frame,
            media: { element, _ in
                element.style.image == "shareExtension:uploadAnimation" ? animation : nil
            },
            trust: .app
        )
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        loomView.trackShareSmoothText()
        view = loomView
        loomView.onEmit = { [weak self] name, _ in
            if name == "cancel" {
                self?.cancelImpl?()
            }
        }
        animation.start(bundle: Self.bundle)
    }

    func set(progress: Double) {
        view?.dispatch("updateProgress", [.double(progress)])
    }

    func markFailed() {
        view?.dispatch("fail", [])
    }

    func markComplete() {
        animation.complete(bundle: Self.bundle)
    }
}
