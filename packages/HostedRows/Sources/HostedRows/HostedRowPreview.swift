#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomUI

public protocol HostedRowPreviewItem: AnyObject {
    func mountPreview(in frame: CGRect) -> (any HostedRowPreviewMount)?
}

public protocol HostedRowPreviewMount: AnyObject {
    var view: LoomView { get }
    func bind(_ item: HostedRowItem, in frame: CGRect, animated: Bool) -> Bool
    func place(in frame: CGRect)
    func updateBackground(animated: Bool, rotated: Bool)
}
