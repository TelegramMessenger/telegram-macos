import Cocoa
import Strings
import TelegramCore

import LoomAppKit
import TelegramContext


public enum QuickPreviewMedia : ValueEquatable {
    public enum Kind: String {
        case sticker, animatedSticker, gif, image, video
    }

    case file(FileMediaReference, Kind)
    case image(ImageMediaReference)
    
    public func isValueEqual(to rhs: QuickPreviewMedia) -> Bool {
        let lhs = self
        switch lhs {
        case let .file(lhsReference, _):
            if case let .file(rhsReference, _) = rhs {
                return lhsReference.media.isEqual(to: rhsReference.media)
            } else {
                return false
            }
        case let .image(lhsReference):
            if case let .image(rhsReference) = rhs {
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
        case let .image(reference):
            return reference
        default:
            return nil
        }
    }
    
    public var kind: Kind {
        switch self {
        case let .file(_, kind): return kind
        case .image: return .image
        }
    }
}

public struct QuickPreviewAnchor {
    private let view: NSView
    private let rect: NSRect?

    public init(view: NSView, rect: NSRect? = nil) {
        self.view = view
        self.rect = rect
    }

    public func rect(in target: NSView? = nil) -> NSRect {
        view.convert(rect ?? view.bounds, to: target)
    }
}

public typealias QuickPreviewTarget = (media: QuickPreviewMedia, anchor: QuickPreviewAnchor?)

public protocol QuickPreviewSource {
    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget?
}

public protocol ModalPreviewProtocol: QuickPreviewSource {
    func fileAtLocationInWindow(_ point: NSPoint) -> (QuickPreviewMedia, NSView?)?
}

public extension ModalPreviewProtocol {
    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget? {
        guard let (media, view) = fileAtLocationInWindow(point) else { return nil }
        return (media, view.map { QuickPreviewAnchor(view: $0) })
    }
}

public func startModalPreviewHandle(_ global: QuickPreviewSource, window: Window, context: any AccountContextProtocol) {
    _ = StickerPreviewHooks.shared.presentStickerPreview(global, window, context, nil, true)
}

@discardableResult
public func startModalPreviewHandle(_ source: QuickPreviewSource, window: Window, context: any AccountContextProtocol, initial: QuickPreviewMedia, anchor: QuickPreviewAnchor?, tracksPress: Bool = true) -> Bool {
    StickerPreviewHooks.shared.presentStickerPreview(source, window, context, (initial, anchor), tracksPress)
}
