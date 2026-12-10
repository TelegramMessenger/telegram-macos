import Cocoa
import TGUIKit
import TelegramContext
import TelegramTheme
#if !arch(arm64)
import Postbox
import TelegramCore
import TelegramMediaResources
#endif
import SceneEffects
import InlineStickerLayer

public final class PremiumDiamondSceneView: NSView, PremiumSceneView {
    #if arch(arm64)
    private let diamondLayer = InteractiveDiamondLayer()
    #else
    private var diamondFallbackLayer: InlineStickerItemLayer?
    #endif

    public var sceneBackground: NSColor = .clear {
        didSet {
            self.layer?.backgroundColor = sceneBackground.cgColor
        }
    }

    public override var isFlipped: Bool {
        return true
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)

        self.acceptsTouchEvents = true
        self.wantsLayer = true
        self.autoresizesSubviews = false
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay
        self.layer?.masksToBounds = true
        self.layer?.isOpaque = true
        self.layer?.disableActions()
        self.layer?.backgroundColor = sceneBackground.cgColor

        #if arch(arm64)
        diamondLayer.lightBackground = !theme.colors.isDark
        self.layer?.addSublayer(diamondLayer)

        self.addGestureRecognizer(NSPanGestureRecognizer(target: diamondLayer, action: #selector(InteractiveDiamondLayer.handlePan(_:))))
        self.addGestureRecognizer(NSClickGestureRecognizer(target: diamondLayer, action: #selector(InteractiveDiamondLayer.handleTap(_:))))
        #endif

        self.layout()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func initFallbackView(context: (any AccountContextProtocol)) {
        #if !arch(arm64)
        guard diamondFallbackLayer == nil else { return }
        let resource = LocalBundleResource(name: "diamond", ext: "tgs")
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
        let fallback = InlineStickerItemLayer(account: context.account, file: file, size: NSMakeSize(120, 120), playPolicy: .loop)
        fallback.superview = self
        fallback.isPlayable = window != nil
        self.layer?.addSublayer(fallback)
        diamondFallbackLayer = fallback
        updateLayout(size: frame.size, transition: .immediate)
        #endif
    }

    public func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
        #if arch(arm64)
        diamondLayer.frame = size.bounds
        #else
        diamondFallbackLayer?.frame = focus(NSMakeSize(120, 120))
        #endif
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.updateLayout(size: newSize, transition: .immediate)
    }

    public override func layout() {
        super.layout()

        self.updateLayout(size: self.frame.size, transition: .immediate)
    }

    public func playAgain() {
    }

    public override func viewDidMoveToWindow() {
        #if arch(arm64)
        self.diamondLayer.isInHierarchy = window != nil
        #else
        self.diamondFallbackLayer?.isPlayable = window != nil
        #endif
    }
}
