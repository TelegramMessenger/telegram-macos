import Foundation

public struct PlatformColor: Equatable {
    var components: [CGFloat]
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) { components = [red, green, blue, alpha] }
    var alpha: CGFloat { components[3] }
    var channels: [CGFloat] { Array(components.prefix(3)) }
}
public struct PaletteAccentColor {
    let accent: PlatformColor
    let messages: [PlatformColor]?
    init(_ accent: PlatformColor, _ messages: [PlatformColor]? = nil) {
        var a = accent
        a.components[3] = 1
        self.accent = a
        self.messages = messages?.map { var c = $0; c.components[3] = 1; return c }
    }
}
