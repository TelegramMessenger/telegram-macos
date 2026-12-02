import Foundation
import LoomCore
import LoomUI

public struct LoomSandboxNatives {
    public var controls: Set<NodeKind>
    public var makeControl: LoomNativeControlFactory?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?

    public init(controls: Set<NodeKind> = [], makeControl: LoomNativeControlFactory? = nil,
                makeGlass: LoomGlassFactory? = nil, makeGlassGroup: LoomGlassGroupFactory? = nil) {
        self.controls = controls.intersection(LoomSandboxViews.nativeControls)
        self.makeControl = makeControl
        self.makeGlass = makeGlass
        self.makeGlassGroup = makeGlassGroup
    }

    public static var installed = LoomSandboxNatives()

    public func apply(to context: inout LoomUIContext) {
        if let makeControl, !controls.isEmpty {
            let kinds = controls
            context.nativeControls = kinds
            context.makeNativeControl = { element, changed in
                kinds.contains(element.kind) ? makeControl(element, changed) : nil
            }
        } else {
            context.nativeControls = []
            context.makeNativeControl = nil
        }
        context.measureNativeControl = nil
        context.previewNativeControl = nil
        context.makeGlass = makeGlass
        context.makeGlassGroup = makeGlassGroup
    }
}
