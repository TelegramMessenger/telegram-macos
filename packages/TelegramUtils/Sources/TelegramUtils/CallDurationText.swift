import Foundation
import Localization

public extension String {
    static func stringForShortCallDurationSeconds(for seconds: Int32) -> String {
        if seconds < 60 {
            return L.call.shortSeconds(Int(seconds))
        }
        else {
            let number = Int(seconds) / 60
            return L.call.shortMinutes(number)
        }
    }
}
