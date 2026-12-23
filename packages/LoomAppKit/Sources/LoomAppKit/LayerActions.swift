import PlatformServices

@discardableResult
public func withoutLayerActions<Result>(unless animated: Bool = false, _ body: () -> Result) -> Result {
    Platform.current.compositor.begin(animated: animated)
    defer { Platform.current.compositor.commit() }
    return body()
}

public enum LayerBatch {
    public static func begin(actions: Bool = true) {
        Platform.current.compositor.begin(animated: actions ? nil : false)
    }

    public static func commit() { Platform.current.compositor.commit() }
    public static func joinFrame() { Platform.current.compositor.openImplicit() }
}
