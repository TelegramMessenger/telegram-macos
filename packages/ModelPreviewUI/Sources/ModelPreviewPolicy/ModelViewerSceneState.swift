import Foundation

public enum ModelViewerLightingOption: String, Equatable, Sendable {
    case studio
    case soft
    case dramatic
}

public enum ModelViewerBackgroundOption: Equatable, Sendable {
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
        let lighting: ModelViewerLightingOption
        switch parts[3] {
        case "soft": lighting = .soft
        case "dramatic": lighting = .dramatic
        default: lighting = .studio
        }
        let background: ModelViewerBackgroundOption
        switch parts[4] {
        case "light": background = .light
        case "dark": background = .dark
        default: background = .theme
        }
        return ModelViewerSceneState(
            wireframe: parts[1] == "1",
            autoRotating: parts[2] == "1",
            lighting: lighting,
            background: background,
            resetToken: parts[5]
        )
    }
}
