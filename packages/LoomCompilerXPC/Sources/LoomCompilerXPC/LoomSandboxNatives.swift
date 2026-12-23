#if os(macOS)
import LoomUI

public struct LoomSandboxNatives {
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?

    public init(makeGlass: LoomGlassFactory? = nil, makeGlassGroup: LoomGlassGroupFactory? = nil) {
        self.makeGlass = makeGlass
        self.makeGlassGroup = makeGlassGroup
    }

    public static var installed = LoomSandboxNatives()

    public func apply(to context: inout LoomUIContext) {
        context.nativeControls = []
        context.makeNativeControl = nil
        context.measureNativeControl = nil
        context.previewNativeControl = nil
        context.makeGlass = makeGlass
        context.makeGlassGroup = makeGlassGroup
    }
}
#endif
