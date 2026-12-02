import Cocoa
import InputDataUI
import LoomUI
import TelegramCore

import TGUIKit
import TelegramContext


public enum QuickPreviewMedia : Equatable {
    case file(FileMediaReference, ModalPreviewControllerView.Type)
    case image(ImageMediaReference, ModalPreviewControllerView.Type)
    
    public static func ==(lhs: QuickPreviewMedia, rhs: QuickPreviewMedia) -> Bool {
        switch lhs {
        case let .file(lhsReference, _):
            if case let .file(rhsReference, _) = rhs {
                return lhsReference.media.isEqual(to: rhsReference.media)
            } else {
                return false
            }
        case let .image(lhsReference, _):
            if case let .image(rhsReference, _) = rhs {
                return lhsReference.media.isEqual(to: rhsReference.media)
            } else {
                return false
            }
        }
    }
    
    public var fileReference: FileMediaReference? {
        switch self {
        case let .file(reference, _):
            return reference
        default:
            return nil
        }
    }
    public var imageReference: ImageMediaReference? {
        switch self {
        case let .image(reference, _):
            return reference
        default:
            return nil
        }
    }
    
    public var viewType: ModalPreviewControllerView.Type {
        switch self {
        case let .file(_, type), let .image(_, type):
            return type
        }
    }
}

public protocol ModalPreviewRowViewProtocol {
    func fileAtPoint(_ point:NSPoint) -> (QuickPreviewMedia, NSView?)?
}

public protocol ModalPreviewProtocol {
    func fileAtLocationInWindow(_ point:NSPoint) -> (QuickPreviewMedia, NSView?)?
    
}

public protocol ModalPreviewControllerView : NSView {
    func updateModalPreview(with reference: QuickPreviewMedia, context: any AccountContextProtocol, animated: Bool)
    func getContentView() -> NSView
}

public func startModalPreviewHandle(_ global: ModalPreviewProtocol, window: Window, context: any AccountContextProtocol) {
    _ = StickerPreviewLoomLibrary.present(global, window: window, context: context)
}

@discardableResult
public func startModalPreviewHandle(_ source: ModalPreviewProtocol, window: Window, context: any AccountContextProtocol, initial: QuickPreviewMedia, anchor: NSView?, tracksPress: Bool = true) -> Bool {
    StickerPreviewLoomLibrary.present(source, window: window, context: context, initial: (initial, anchor), tracksPress: tracksPress)
}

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
