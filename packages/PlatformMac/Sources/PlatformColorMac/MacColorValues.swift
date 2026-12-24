import CoreGraphics
import Foundation
import PlatformServices

private let standardSpace = CGColorSpace(name: CGColorSpace.sRGB)
private let noColor = CGColor(gray: 0, alpha: 0)

public extension PlatformColorSpace {
    init?(_ space: CGColorSpace) {
        if let name = space.name, let named = CGColorSpace(name: name), CFEqual(named, space) {
            self = .named(name as String)
        } else if let profile = space.copyICCData() {
            self = .profile(profile as Data)
        } else {
            return nil
        }
    }

    var cgColorSpace: CGColorSpace? {
        switch self {
        case .sRGB: return standardSpace
        case let .named(name): return CGColorSpace(name: name as CFString)
        case let .profile(data): return CGColorSpace(iccData: data as CFData)
        }
    }
}

public extension PlatformColor {
    init(_ color: CGColor) {
        guard let space = color.colorSpace.flatMap(PlatformColorSpace.init), let values = color.components else {
            self.init(red: 0, green: 0, blue: 0, alpha: 0)
            return
        }
        self.init(space: space, components: values)
    }

    func convertedToSRGBUsingColorSync() -> PlatformColor? {
        guard let target = standardSpace,
              let components = cgColor.converted(to: target, intent: .defaultIntent, options: nil)?.components else { return nil }
        return PlatformColor(space: .sRGB, components: components)
    }

    var convertedToSRGB: PlatformColor? {
        space == .sRGB ? self : standardSpace.flatMap { cgColor.converted(to: $0, intent: .defaultIntent, options: nil) }.map(PlatformColor.init)
    }

    var cgColor: CGColor {
        guard let space = space.cgColorSpace, components.count == space.numberOfComponents + 1 else { return noColor }
        return CGColor(colorSpace: space, components: components) ?? noColor
    }
}
