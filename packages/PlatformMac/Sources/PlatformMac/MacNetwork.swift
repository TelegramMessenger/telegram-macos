import Foundation
import Network
import PlatformServices

final class MacNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        guard #available(macOS 10.15, *) else {
            queue.async { handler(.unknown) }
            return PlatformBlockObservation {}
        }
        let monitor = nw_path_monitor_create()
        nw_path_monitor_set_update_handler(monitor) { path in
            handler(PlatformNetworkPath(isConnected: nw_path_get_status(path) == nw_path_status_satisfied,
                                        isMetered: nw_path_is_expensive(path) || nw_path_is_constrained(path)))
        }
        nw_path_monitor_set_queue(monitor, queue)
        nw_path_monitor_start(monitor)
        return PlatformBlockObservation { nw_path_monitor_cancel(monitor) }
    }
}
