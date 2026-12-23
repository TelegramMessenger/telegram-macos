import AppKit
import PlatformServices

extension MacScreens: PlatformWindowInspecting {
    func inspectWindow(number: Int) -> PlatformWindowInfo? {
        guard number > 0, let id = CGWindowID(exactly: number),
              let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first,
              let layer = info[kCGWindowLayer as String] as? Int, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
        let title = (info[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let frame = CGRect(x: rect.minX, y: (primary?.frame.height ?? 0) - rect.maxY, width: rect.width, height: rect.height)
        return PlatformWindowInfo(processIdentifier: pid, layer: layer, ownerName: info[kCGWindowOwnerName as String] as? String, title: title, frame: frame)
    }
}
