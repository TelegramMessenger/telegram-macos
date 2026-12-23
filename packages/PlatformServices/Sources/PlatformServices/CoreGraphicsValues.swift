#if canImport(CoreGraphics)
import CoreGraphics
import Foundation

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

public extension PlatformPicture {
    func transformed(by transform: CGAffineTransform) -> PlatformPicture {
        transformed(by: AffineTransform(m11: transform.a, m12: transform.b, m21: transform.c, m22: transform.d, tX: transform.tx, tY: transform.ty))
    }
}

private let standardSpace = CGColorSpace(name: CGColorSpace.sRGB)
private let noColor = CGColor(colorSpace: CGColorSpaceCreateDeviceGray(), components: [0, 0])!

public extension PlatformColor {
    init(_ color: CGColor) {
        let space = color.colorSpace.flatMap(PlatformColorSpace.init)
        self.init(space: space ?? .sRGB, components: space.flatMap { _ in color.components } ?? [0, 0, 0, 0])
    }

    var cgColor: CGColor {
        guard let space = space.cgColorSpace, components.count == space.numberOfComponents + 1 else { return noColor }
        return CGColor(colorSpace: space, components: components) ?? noColor
    }
}
#endif
