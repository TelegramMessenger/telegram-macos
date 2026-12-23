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
        guard let info = Platform.current.screens.windowInfo(number: number), info.layer == 0, info.processIdentifier != getpid(),
              info.frame.width >= minimumSize.width, info.frame.height >= minimumSize.height,
              let app = Platform.current.workspace.runningApplication(processIdentifier: info.processIdentifier), app.canActivate,
              let name = app.localizedName ?? info.ownerName, !name.isEmpty else { return nil }
        return AIFloatingExternalWindow(number: number, pid: info.processIdentifier, appName: name, bundleId: app.bundleIdentifier, title: info.title, frame: info.frame)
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
