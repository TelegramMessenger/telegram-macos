import PlatformServices
import Foundation
import LoomCore
import LoomUI
import TelegramCore
import TelegramTheme

public struct StoryCreationLink: Codable {
    public let url: String
    public let title: String

    private static let width = 72.0
    private static let height = 7.0
    private static let x = 50.0
    private static let y = 78.0

    public var area: MediaArea {
        return .link(coordinates: .init(x: Self.x, y: Self.y, width: Self.width, height: Self.height, rotation: 0, cornerRadius: nil), url: url)
    }

    package func overlay(size: CGSize) -> PlatformImage? {
        TelegramThemeInk.storyLink.renderIfPossible(state: ["title": .string(title), "width": .double(size.width), "height": .double(size.height),
            "area": [.double(Self.x), .double(Self.y), .double(Self.width), .double(Self.height)]], theme: .light, size: size) { $0.renderedImage(scale: 1, colorSpace: LoomRasterSpace.sRGB) }.map { PlatformImage($0) }
    }
}
