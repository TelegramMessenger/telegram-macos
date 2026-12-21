import Foundation
import LoomCore

public extension LoomRuntime {
    func pointSize(of slot: String) -> CGSize? {
        guard let pair = value(of: slot)?.asList, pair.count == 2,
              let width = pair[0].asDouble, width.isFinite, width > 0,
              let height = pair[1].asDouble, height.isFinite, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}
