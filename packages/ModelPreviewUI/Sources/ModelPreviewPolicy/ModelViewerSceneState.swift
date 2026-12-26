import Foundation

public enum ModelViewerLightingOption: String, Equatable, Sendable {
    case studio
    case soft
    case dramatic
}

public enum ModelViewerBackgroundOption: String, Equatable, Sendable {
    case light
    case dark
    case theme
}

public struct ModelViewerSceneState: Equatable, Sendable {
    public let wireframe: Bool
    public let autoRotating: Bool
    public let lighting: ModelViewerLightingOption
    public let background: ModelViewerBackgroundOption
    public let resetToken: String

    public init(wireframe: Bool, autoRotating: Bool, lighting: ModelViewerLightingOption, background: ModelViewerBackgroundOption, resetToken: String) {
        self.wireframe = wireframe
        self.autoRotating = autoRotating
        self.lighting = lighting
        self.background = background
        self.resetToken = resetToken
    }

    public static func parse(_ imageName: String) -> ModelViewerSceneState? {
        let parts = imageName.split(separator: ":").map(String.init)
        guard parts.count >= 6 else { return nil }
        return ModelViewerSceneState(
            wireframe: parts[1] == "1",
            autoRotating: parts[2] == "1",
            lighting: ModelViewerLightingOption(rawValue: parts[3]) ?? .studio,
            background: ModelViewerBackgroundOption(rawValue: parts[4]) ?? .theme,
            resetToken: parts[5]
        )
    }
}
