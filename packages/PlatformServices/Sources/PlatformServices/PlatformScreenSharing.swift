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

public extension PlatformShareSource {
    static func identifier(_ kind: Kind, _ number: Int) -> String {
        "desktop_capturer_\(kind == .screen ? "screen" : "window")_\(number)"
    }

    static func screens(_ screens: [(number: Int, width: Int, height: Int)]) -> [PlatformShareSource] {
        screens.enumerated().map { index, screen in
            PlatformShareSource(id: identifier(.screen, screen.number), kind: .screen, title: screens.count > 1 ? "Screen \(index + 1)" : "Screen",
                                pixelWidth: screen.width, pixelHeight: screen.height)
        }
    }

    static func window(_ number: Int, title: String, width: Int, height: Int) -> PlatformShareSource? {
        guard title.contains(where: { !$0.isWhitespace }) else { return nil }
        return PlatformShareSource(id: identifier(.window, number), kind: .window, title: title, pixelWidth: width, pixelHeight: height)
    }
}

public protocol PlatformScreenSharing: AnyObject {
    func sources() -> [PlatformShareSource]
    func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation
    func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview?
}

public protocol PlatformListedScreenSharing: PlatformScreenSharing {
    func currentSources() -> (screens: [PlatformShareSource], windows: [PlatformShareSource])
    func repeatReading(_ read: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformListedScreenSharing {
    func sources() -> [PlatformShareSource] {
        let current = currentSources()
        return current.screens + current.windows
    }

    func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation {
        var known: [PlatformShareSource] = []
        let watch = PlatformWatch(queue: .main, handler: handler)
        watch.follow(repeatReading { [weak watch, self] in
            guard let watch else { return }
            let current = currentSources()
            known = Self.keepingPlaces(of: known, in: current.windows)
            watch.refresh { $0(current.screens + known) }
        })
        return watch
    }

    static func keepingPlaces(of known: [PlatformShareSource], in current: [PlatformShareSource]) -> [PlatformShareSource] {
        let kept = known.compactMap { old in current.first { $0.id == old.id } }
        return kept + current.filter { new in !known.contains { $0.id == new.id } }
    }
}
