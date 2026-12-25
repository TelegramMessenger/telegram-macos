import Foundation
import TelegramCore
import TelegramMediaResources
import ThemeSettings

public extension Wallpaper {
    var dimensions: NSSize {
        switch self {
        case let .file(_, file, _, _, _):
            return file.dimensions?.size ?? NSMakeSize(300, 300)
        case let .image(representations, _):
            return largestImageRepresentation(representations)!.dimensions.size
        case let .custom(representation, _):
            return representation.dimensions.size
        case .color:
            return NSMakeSize(300, 300)
        default:
            return .zero
        }
    }
}
