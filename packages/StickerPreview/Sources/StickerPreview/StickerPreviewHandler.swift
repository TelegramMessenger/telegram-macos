import Cocoa
import IdentifiedEquatable
import TelegramCore

import TGUIKit
import TelegramContext


public enum QuickPreviewMedia : ValueEquatable {
    case file(FileMediaReference, ModalPreviewControllerView.Type)
    case image(ImageMediaReference, ModalPreviewControllerView.Type)
    
    public func isValueEqual(to rhs: QuickPreviewMedia) -> Bool {
        let lhs = self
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
    _ = StickerPreviewHooks.shared.presentStickerPreview(global, window, context, nil, true)
}

@discardableResult
public func startModalPreviewHandle(_ source: ModalPreviewProtocol, window: Window, context: any AccountContextProtocol, initial: QuickPreviewMedia, anchor: NSView?, tracksPress: Bool = true) -> Bool {
    StickerPreviewHooks.shared.presentStickerPreview(source, window, context, (initial, anchor), tracksPress)
}
