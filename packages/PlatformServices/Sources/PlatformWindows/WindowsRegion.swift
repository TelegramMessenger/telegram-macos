#if os(Windows)
import Dispatch
import Foundation
import PlatformServices

public enum WindowsRegion {
    private static let settleTime = 0.25
    static let watch = WindowsRegistryWatch(#"Control Panel\International"#)
    private static let observation = watch?.follow(settled { SystemLanguage.refresh() })

    static func settled(_ change: @escaping () -> Void) -> () -> Void {
        var last: DispatchWorkItem?
        return {
            last?.cancel()
            let item = DispatchWorkItem(block: change)
            last = item
            DispatchQueue.main.asyncAfter(deadline: .now() + settleTime, execute: item)
        }
    }

    public static func start() {
        _ = observation
    }
}
#endif
