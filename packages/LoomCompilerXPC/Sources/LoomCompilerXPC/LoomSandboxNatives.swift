import LoomUI

public struct LoomSandboxNatives {
    #if canImport(AppKit)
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
        #if canImport(AppKit)
        context.makeNativeControl = nil
        context.previewNativeControl = nil
        context.makeGlass = makeGlass
        context.makeGlassGroup = makeGlassGroup
        #endif
    }
}
