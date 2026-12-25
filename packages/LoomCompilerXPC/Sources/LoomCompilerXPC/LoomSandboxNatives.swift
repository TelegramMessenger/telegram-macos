import LoomUI

public struct LoomSandboxNatives {
    #if canImport(AppKit) && !LOOM_PORTABLE
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?

    public init(makeGlass: LoomGlassFactory? = nil, makeGlassGroup: LoomGlassGroupFactory? = nil) {
        self.makeGlass = makeGlass
        self.makeGlassGroup = makeGlassGroup
    }
    #else
    public init() {}
    #endif

    public static var installed = LoomSandboxNatives()

    public func apply(to context: inout LoomUIContext) {
        context.nativeControls = []
        context.measureNativeControl = nil
        #if canImport(AppKit) && !LOOM_PORTABLE
        context.makeNativeControl = nil
        context.previewNativeControl = nil
        context.makeGlass = makeGlass
        context.makeGlassGroup = makeGlassGroup
        #endif
    }
}
