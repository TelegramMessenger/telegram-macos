import Cocoa
import Localization
import LoomCore
import LoomUI
import TGUIKit

private final class ShareUploadAnimationControl: LoomNativeControl {
    private static let size = CGSize(width: 150, height: 150)
    private let animationView = SE_LottiePlayerView(frame: CGRect(origin: .zero, size: size))

    var view: NSView { animationView }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func start(bundle: Bundle) {
        play("duck_uploads", policy: .loop, bundle: bundle)
    }

    func complete(bundle: Bundle) {
        play("duck_upload_complete", policy: .toEnd(from: animationView.currentFrame ?? 0), bundle: bundle)
    }

    private func play(_ name: String, policy: SE_LottiePlayPolicy, bundle: Bundle) {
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

final class SEModalProgressView: View {
    private static let libraries = LoomLibraries()
    private static let bundle = Bundle(for: SEModalProgressView.self)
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
    private var loomView: LoomView?
    var cancelImpl: (() -> Void)?

    override init() {
        super.init()
        guard let document = Self.document else { return }
        let animation = self.animation
        let loomView = LoomView(
            document: document,
            context: shareExtensionLoomContext(theme, libraries: Self.libraries),
            initialState: ["smoothText": .bool(backingScaleFactor == 1)],
            frame: bounds,
            media: { element, _ in
                element.style.image == "shareExtension:uploadAnimation" ? animation : nil
            },
            trust: .app
        )
        loomView.onEmit = { [weak self] name, _ in
            if name == "cancel" {
                self?.cancelImpl?()
            }
        }
        loomView.autoresizingMask = [.width, .height]
        self.loomView = loomView
        autoresizesSubviews = true
        addSubview(loomView)
        animation.start(bundle: Self.bundle)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTextSmoothing()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateTextSmoothing()
    }

    private func updateTextSmoothing() {
        loomView?.publish("smoothText", .bool(backingScaleFactor == 1))
    }

    func set(progress: CGFloat) {
        let percent = Int(ceil(progress * 100))
        let uploading = L.shareExtension.uploading("\(L.unscoped.bullet) \(percent)%")
        loomView?.handle("updateProgress", [.double(Double(progress)), .string(uploading)])
    }

    func markComplete() {
        animation.complete(bundle: Self.bundle)
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
