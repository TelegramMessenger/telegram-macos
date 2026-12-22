import CoreGraphics
import Foundation
import PlatformServices

struct AIFloatingExternalWindow {
    let number: Int
    let pid: pid_t
    let appName: String
    let bundleId: String?
    let title: String?
    let frame: NSRect

    static let minimumSize = NSSize(width: 80, height: 60)

    static func resolve(number: Int) -> AIFloatingExternalWindow? {
        guard number > 0, let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first else {
            return nil
        }
        return make(number: number, info: info, ownPid: getpid(), primaryHeight: Platform.current.screens.primary?.frame.height ?? 0) { pid in
            guard let app = Platform.current.workspace.runningApplication(processIdentifier: pid), app.canActivate else {
                return nil
            }
            return (app.localizedName, app.bundleIdentifier)
        }
    }

    static func make(number: Int, info: [String: Any], ownPid: pid_t, primaryHeight: CGFloat, app: (pid_t) -> (name: String?, bundleId: String?)?) -> AIFloatingExternalWindow? {
        guard (info[kCGWindowLayer as String] as? Int) == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPid else {
            return nil
        }
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= minimumSize.width, rect.height >= minimumSize.height else {
            return nil
        }
        guard let owner = app(pid), let name = owner.name ?? info[kCGWindowOwnerName as String] as? String, !name.isEmpty else {
            return nil
        }
        let title = (info[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let frame = NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        return AIFloatingExternalWindow(number: number, pid: pid, appName: name, bundleId: owner.bundleId, title: title, frame: frame)
    }

    var key: String {
        return "mac-app-" + (bundleId ?? appName)
    }

    var displayTitle: String {
        return title.map { "\(appName) · \($0)" } ?? appName
    }

    var isRunning: Bool {
        return Platform.current.workspace.runningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
    }

    var cornerRadius: CGFloat {
        if #available(macOS 26.0, *) {
            return 16
        }
        return 10
    }

    static let browserBundles: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary", "company.thebrowser.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "app.zen-browser.zen", "org.chromium.Chromium"]

    var isBrowser: Bool {
        return bundleId.map { AIFloatingExternalWindow.browserBundles.contains($0) } ?? false
    }

    var context: String {
        let bundle = bundleId.map { " (\($0))" } ?? ""
        let window = title.map { " Its window “\($0)” was in front of the user." } ?? ""
        let name = appName.replacingOccurrences(of: "\"", with: "\\\"")
        let browser = isBrowser ? " It is a web browser: searching, looking things up, finding pictures and opening pages happen in this browser on the Mac, not with your own web tools, unless the user asks otherwise. To give the user a picture or file from it, save it on the Mac and copy it into your VM with get_mac_file, then send it with send_file." : ""
        return "[The user attached you to the Mac app “\(appName)”\(bundle) on this Mac.\(window) Requests are about this app unless they clearly are not.\(browser) Look at it with the Mac apps tools first: inspect_mac_apps with snapshot --app \"\(name)\" -i --compact, then act in it with operate_mac_apps and take a new snapshot to check the result. Anything that sends, buys, deletes or publishes asks the user first. If the Mac apps tools are not available, tell the user to turn on Mac apps in Dictator → Plugins.]"
    }
}
