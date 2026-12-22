import Foundation
import SwiftSignalKit

public enum Reachability {
    public enum NetworkType: Equatable {
        case none
        case wifi
        case cellular
    }

    public static var networkType: Signal<NetworkType, NoError> {
        return .single(.wifi)
    }
}
