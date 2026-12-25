import Cocoa
import LoomCore
import LoomUI
import LoomAppKit; import TelegramThemeShare
import Colors
import LottiePlayer
import LottieRenderXPC
import SwiftSignalKit

extension LottieRemoteRenderer: @retroactive LottieRendererBridge {
    public func setColor(_ color: PlatformColor, forKeyPath keyPath: String) {
        guard let rgb = color.nsColor.usingColorSpace(.deviceRGB) else { return }
        setColor(keyPath: keyPath, red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }
}

final class ShareLottieView: LottiePlayerView {
    private let started = MetaDisposable()

    func play(_ animation: LottieAnimation) {
        set(animation)
        layer?.contentsGravity = .resizeAspect
        layer?.contents = theme.icons[.chatEntertainmentSticker]
        started.set((state |> filter { ![.initializing, .failed].contains($0) } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in self?.layer?.contents = nil }))
    }
}

final class ShareUploadAnimationControl: LoomNativeControl {
    private static let size = CGSize(width: 150, height: 150)
    private let animationView = ShareLottieView(frame: CGRect(origin: .zero, size: size))

    var view: NSView { animationView }

    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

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
    private static let libraries = LoomLibraries()
    private static let bundle = Bundle(for: ShareUploadProgress.self)
    private static let document: Document? = {
        do {
            guard let url = bundle.url(forResource: "share.extension.progress", withExtension: "loomb") else {
                NSLog("ShareLoom: missing share.extension.progress.loomb")
                return nil
            }
            return try Document(data: Data(contentsOf: url), limits: .bundled)
        } catch {
            NSLog("ShareLoom: failed to load share.extension.progress.loomb: %@", String(describing: error))
            return nil
        }
    }()

    private let animation = ShareUploadAnimationControl()
    let view: LoomView?
    var cancelImpl: (() -> Void)?

    init(frame: CGRect) {
        guard let document = Self.document else {
            view = nil
            return
        }
        let animation = self.animation
        let loomView = LoomView(
            document: document,
            context: shareExtensionLoomContext(theme, libraries: Self.libraries),
            initialState: ["smoothText": .bool(System.backingScale == 1)],
            frame: frame,
            media: { element, _ in
                element.style.image == "shareExtension:uploadAnimation" ? animation : nil
            },
            trust: .app
        )
        loomView.autoresizingMask = [.width, .height]
        loomView.backgroundToken = "clear"
        loomView.onWindowChange = { [weak loomView] change in
            let window: NSWindow?
            switch change {
            case let .attachment(attached):
                window = attached
            case let .backingProperties(changed):
                window = changed
            }
            loomView?.publish("smoothText", .bool((window?.backingScaleFactor ?? System.backingScale) == 1))
        }
        view = loomView
        loomView.onEmit = { [weak self] name, _ in
            if name == "cancel" {
                self?.cancelImpl?()
            }
        }
        animation.start(bundle: Self.bundle)
    }

    func set(progress: Double) {
        view?.handle("updateProgress", [.double(progress)])
    }

    func markFailed() {
        view?.handle("fail", [])
    }

    func markComplete() {
        animation.complete(bundle: Self.bundle)
    }
}
