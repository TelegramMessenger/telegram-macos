import Foundation
import LoomCore

public extension Value {
    var positivePointSize: CGSize? {
        guard let pair = asList, pair.count == 2,
              let width = pair[0].asDouble, width.isFinite, width > 0,
              let height = pair[1].asDouble, height.isFinite, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}
