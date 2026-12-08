import Cocoa
import InputDataUI
import LoomUI
import TGUIKit
import TelegramContext
import TelegramMediaUtils

final class PreviewModalView: View {
    private(set) var contentView: ModalPreviewControllerView?
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    func update(with preview: QuickPreviewMedia, context: any AccountContextProtocol, animated: Bool) {
        
        let viewType = preview.viewType
        var changed = false
        if contentView == nil || !contentView!.isKind(of: viewType)  {
            if animated {
                let current = self.contentView
                self.contentView = nil
                current?.layer?.animateScaleSpring(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak current] completed in
                    if completed {
                        current?.removeFromSuperview()
                    }
                })
            } else {
                self.contentView?.removeFromSuperview()
            }
            
            self.contentView = viewType.init(frame:NSZeroRect)
            self.addSubview(self.contentView!)
            changed = true
        }
        contentView?.frame = bounds
        contentView?.updateModalPreview(with: preview, context: context, animated: animated && !changed)
        
        if animated {
            contentView?.layer?.animateScaleSpring(from: 0.5, to: 1.0, duration: 0.2)
        }
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class PreviewModalController: ModalViewController, ModalSourceScalingPresentation {
    private let loomContent: LoomScreenController
    private let tracksPress: Bool
    var stopTracking: (() -> Void)?

    static func previewSize(in window: Window) -> NSSize {
        NSMakeSize(min(window.frame.width - 50, 500), min(window.frame.height - 50, 500))
    }

    init(size: NSSize, loomContent: LoomScreenController, tracksPress: Bool) {
        self.loomContent = loomContent
        self.tracksPress = tracksPress
        super.init(frame: NSRect(origin: .zero, size: size))
        bar = .init(height: 0)
    }

    override func initializer() -> NSView {
        loomContent._window = _window
        loomContent.loadViewIfNeeded(_frameRect)
        return loomContent.view
    }

    override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat) -> ModalPresentationSurface? {
        let surface = LoomModalView.makeControllerSurface(
            view, size: bounds.size, in: parent,
            style: .init(dim: background.cgColor, background: containerBackground.cgColor, border: borderColor?.cgColor, cornerRadius: cornerRadius, inset: inset, closable: false)
        )
        surface.layer?.masksToBounds = true
        if handleEvents {
            surface.onBackgroundClick = { [weak self] in self?.modalBackgroundClick() }
        }
        return .init(rootView: surface, containerView: surface.containerView, clippedContainerView: surface.clippedContainerView, resize: surface.resizeControllerSurface)
    }

    override var containerBackground: NSColor {
        return .clear
    }
    
    override func becomeFirstResponder() -> Bool? {
        return nil
    }
    
    override var handleEvents:Bool {
        return !tracksPress
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        readyOnce()
    }

    override func viewWillDisappear(_ animated: Bool) {
        stopTracking?()
        super.viewWillDisappear(animated)
    }
}
