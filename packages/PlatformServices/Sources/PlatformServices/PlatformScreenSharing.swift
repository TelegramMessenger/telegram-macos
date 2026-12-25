public struct PlatformShareSource: Equatable {
    public enum Kind { case screen, window }

    public let id: String
    public let kind: Kind
    public let title: String
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(id: String, kind: Kind, title: String, pixelWidth: Int, pixelHeight: Int) {
        (self.id, self.kind, self.title) = (id, kind, title)
        (self.pixelWidth, self.pixelHeight) = (pixelWidth, pixelHeight)
    }
}

public struct PlatformSharePreviewSettings: Equatable {
    public var maximumWidth: Int
    public var maximumHeight: Int
    public var framesPerSecond: Double
    public var showsCursor: Bool

    public init(maximumWidth: Int, maximumHeight: Int, framesPerSecond: Double, showsCursor: Bool) {
        (self.maximumWidth, self.maximumHeight) = (maximumWidth, maximumHeight)
        (self.framesPerSecond, self.showsCursor) = (framesPerSecond, showsCursor)
    }
}

public protocol PlatformSharePreview: AnyObject {
    var content: AnyObject { get }
    func setRunning(_ running: Bool)
}

public protocol PlatformScreenSharing: AnyObject {
    func sources() -> [PlatformShareSource]
    func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation
    func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview?
}
