import Cocoa
import LoomCore
import LoomUI

public protocol GiftCraftingAreaProviding: AnyObject {
    var onState: ((Value) -> Void)? { get set }
    func handle(_ event: String, _ arguments: [Value])
    func apply(_ data: GiftCraftingAreaData?)
    func handlesImage(_ name: String) -> Bool
    func loadImage(_ name: String, update: @escaping (CGImage?, Bool) -> Void)
    func inlineMedia(_ id: String, size: CGSize) -> LoomInlineMedia?
    func makeLayer(_ name: String) -> LoomHostedLayer?
    func makeMedia(_ name: String) -> LoomNativeControl?
}
