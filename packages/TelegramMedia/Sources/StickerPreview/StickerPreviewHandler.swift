import Strings
import TelegramCore

import Foundation
import LoomCore
import LoomUI
import PlatformServices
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
    private let view: PlatformHost
    private let rect: NSRect?

    public init(view: PlatformHost, rect: NSRect? = nil) {
        self.view = view
        self.rect = rect
    }

    public func rect(in target: PlatformHost? = nil) -> NSRect {
        view.rect(rect ?? view.bounds, toHost: target)
    }
}

public typealias QuickPreviewTarget = (media: QuickPreviewMedia, anchor: QuickPreviewAnchor?)

public protocol QuickPreviewSource {
    func previewTarget(atWindowPoint point: NSPoint) -> QuickPreviewTarget?
}

public func startModalPreviewHandle(_ global: QuickPreviewSource, window: PlatformWindow, context: any AccountContextProtocol) {
    _ = StickerPreviewHooks.shared.presentStickerPreview(global, window, context, nil, true)
}

@discardableResult
public func startModalPreviewHandle(_ source: QuickPreviewSource, window: PlatformWindow, context: any AccountContextProtocol, initial: QuickPreviewMedia, anchor: QuickPreviewAnchor?, tracksPress: Bool = true) -> Bool {
    StickerPreviewHooks.shared.presentStickerPreview(source, window, context, (initial, anchor), tracksPress)
}
