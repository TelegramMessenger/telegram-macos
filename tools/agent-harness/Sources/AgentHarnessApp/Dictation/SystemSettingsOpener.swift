import AppKit
import HarnessCore

@MainActor
enum SystemSettingsOpener {
    static let bundleIdentifier = "com.apple.systempreferences"
    private static var request = 0
    private static var polls = 0
    private static var timer: Timer?

    static func open(_ kind: DictationPermissionKind) {
        let cold = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
        request += 1
        let current = request
        guard let url = URL(string: DictationPermissions.settingsURL(kind)) else { return }
        if !NSWorkspace.shared.open(url), let legacy = URL(string: DictationPermissions.legacySettingsURL(kind)) {
            NSWorkspace.shared.open(legacy)
        }
        timer?.invalidate()
        timer = nil
        guard cold else { return }
        polls = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                retry(url, request: current)
            }
        }
    }

    private static func retry(_ url: URL, request current: Int) {
        polls += 1
        guard current == request, polls <= 100 else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard hasWindow() else { return }
        timer?.invalidate()
        timer = nil
        for delay in [0.35, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if current == request {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    static func windows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    static func hasWindow() -> Bool {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.processIdentifier else {
            return false
        }
        return windows().contains { window in
            (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid && (window[kCGWindowLayer as String] as? Int) == 0
        }
    }

    static func settingsFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.processIdentifier else { return nil }
        var best: CGRect?
        for window in windows() {
            guard (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 300, frame.height >= 200 else {
                continue
            }
            if best.map({ frame.width * frame.height > $0.width * $0.height }) ?? true {
                best = frame
            }
        }
        return best
    }

    static func focus() -> DictationSettingsFocus {
        DictationSettingsFocus(
            settingsOpen: hasWindow(),
            settingsFrontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier,
            teleharnessActive: NSApp.isActive
        )
    }
}
