import Cocoa
import LoomCore
import LoomUI
import LoomAppKit; import TelegramThemeShare

final class ShareUploadAnimationControl: LoomNativeControl {
    private static let size = CGSize(width: 150, height: 150)
    private let animationView = SE_LottiePlayerView(frame: CGRect(origin: .zero, size: size))

    var view: NSView { animationView }

    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func start(bundle: Bundle) {
        play("duck_uploads", policy: .loop, bundle: bundle)
    }

    func complete(bundle: Bundle) {
        play("duck_upload_complete", policy: .toEnd(from: animationView.currentFrame ?? 0), bundle: bundle)
    }

    func play(_ name: String, policy: SE_LottiePlayPolicy, bundle: Bundle) {
        guard let url = bundle.url(forResource: name, withExtension: "tgs"),
              let data = try? Data(contentsOf: url) else {
            return
        }
        animationView.set(SE_LottieAnimation(
            compressed: data,
            key: .init(key: .bundle(name), size: Self.size),
            playPolicy: policy
        ))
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

    func markComplete() {
        animation.complete(bundle: Self.bundle)
    }
}

enum SEModalToast {
    private static let libraries = LoomLibraries()
    private static let document: Document? = {
        guard let url = Bundle(for: ShareUploadProgress.self).url(forResource: "share.extension.toast", withExtension: "loomb") else {
            NSLog("ShareLoom: missing share.extension.toast.loomb")
            return nil
        }
        return try? Document(data: Data(contentsOf: url), limits: .bundled)
    }()

    static func show(for window: Window, text: String) {
        guard let document else { return }
        let target = LoomModalView.windowRedirect?(window) ?? window
        let maxSize = LoomModalView.parentViewRedirect?(target)?.frame.size ?? target.frame.size
        let colors = presentation.colors
        let loomView = LoomView(
            document: document,
            context: shareExtensionLoomContext(theme, libraries: libraries),
            initialState: [
                "text": .string(text),
                "dark": .bool(colors.isDark),
                "tint": .string(colors.background.loomSRGBHex),
                "rim": .string(colors.text.withAlphaComponent(0.12).loomSRGBHex),
                "shadowColor": .string(colors.text.loomSRGBHex),
                "textWidth": .double(Double(max(1, min(400, maxSize.width - 80)))),
                "titleWidth": .double(Double(max(1, min(380, maxSize.width - 120)))),
                "smoothText": .bool(window.backingScaleFactor == 1),
            ],
            frame: .zero,
            trust: .app
        )
        loomView.backgroundToken = "clear"
        loomView.acceptsFocus = false
        loomView.updateNow()
        let natural = loomView.layoutEngine.size(loomView.runtime.root, CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
        let size = NSSize(width: ceil(natural.width), height: ceil(natural.height))
        loomView.frame = NSRect(origin: .zero, size: size)
        guard let notice = LoomModalView.present(
            loomView,
            size: size,
            for: window,
            style: LoomModalView.Style(dim: nil, closable: true, shadow: false),
            appear: .scaleCenter,
            options: [.overlay, .contentBelowBackground, .redirectMouseAfterClosing]
        ) else { return }
        loomView.onEmit = { [weak notice] name, _ in
            guard name == "invoke" else { return }
            notice?.close()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + readingSeconds(text)) { [weak notice] in
            notice?.close()
        }
    }

    static func readingSeconds(_ text: String) -> Double {
        let words = (text + " ").trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return max(min(Double(words.utf16.count) * 60 / 180 / 6, 10), 5)
    }
}
