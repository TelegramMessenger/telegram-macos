import AppKit
import CoreServices
import PlatformServices
import QuickLookThumbnailing

final class MacRunningApplication: PlatformRunningApplication {
    let application: NSRunningApplication

    init(_ application: NSRunningApplication) { self.application = application }

    var localizedName: String? { application.localizedName }
    var bundleIdentifier: String? { application.bundleIdentifier }
    var bundleURL: URL? { application.bundleURL }
    var canActivate: Bool { application.activationPolicy != .prohibited }

    var isTerminated: Bool { application.isTerminated }
    var isCurrent: Bool { application == NSRunningApplication.current }
    func activate() {
        if #available(macOS 14.0, *) {
            application.activate(from: NSRunningApplication.current, options: [])
        } else {
            application.activate(options: [])
        }
    }

    func terminate() -> Bool { application.terminate() }
}

extension MacPlatform {
    public static var hasActiveConsoleSession: Bool {
        isActiveConsoleSession(CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    static func isActiveConsoleSession(_ session: [String: Any]?) -> Bool {
        guard let session, session[kCGSessionOnConsoleKey] as? Bool == true,
              session[kCGSessionLoginDoneKey] as? Bool == true else { return false }
        // macOS may omit the lock key on an unlocked console.
        guard let locked = session["CGSSessionScreenIsLocked"] else { return true }
        return locked as? Bool == false
    }
}

final class MacWorkspace: PlatformWorkspace, PlatformAccessibility {
    func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        NSRunningApplication(processIdentifier: processIdentifier).map(MacRunningApplication.init)
    }

    var frontmostApplication: PlatformRunningApplication? { workspace.frontmostApplication.map(MacRunningApplication.init) }
    func runningApplications(withBundleIdentifier bundleIdentifier: String) -> [PlatformRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).map(MacRunningApplication.init)
    }

    private var workspace: NSWorkspace { NSWorkspace.shared }
    lazy var distributed: NotificationCenter = DistributedNotificationCenter.default()
    func open(_ url: URL) -> Bool { workspace.open(url) }
    @discardableResult func openSettings(_ page: PlatformSettingsPage) -> Bool {
        guard let address = Self.settingsAddress(of: page) else {
            launchApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"), activates: true, addsToRecentItems: true)
            return true
        }
        return workspace.open(address)
    }

    static func settingsAddress(of page: PlatformSettingsPage) -> URL? {
        let pane: String
        switch page {
        case .storage: return nil
        case .notifications: return URL(string: "x-apple.systempreferences:com.apple.preference.notifications")
        case .microphone: pane = "Privacy_Microphone"
        case .camera: pane = "Privacy_Camera"
        case .speechRecognition: pane = "Privacy_SpeechRecognition"
        case .sharing: pane = "Privacy_ScreenCapture"
        case .accessibility: pane = "Privacy_Accessibility"
        case .inputMonitoring:
            if #available(macOS 10.15, *) { pane = "Privacy_ListenEvent" } else { pane = "Privacy_Accessibility" }
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    func open(_ urls: [URL], withApplicationAt application: URL) {
        if #available(macOS 10.15, *) {
            workspace.open(urls, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            _ = try? workspace.open(urls, withApplicationAt: application, options: [], configuration: [:])
        }
    }

    func openFile(_ path: String) -> Bool { workspace.openFile(path) }
    func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool {
        workspace.setIcon(image?.nativeImage, forFile: path, options: [])
    }

    func activateFileViewerSelecting(_ urls: [URL]) { workspace.activateFileViewerSelecting(urls) }
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { workspace.urlForApplication(withBundleIdentifier: bundleIdentifier) }
    func urlsForApplications(withBundleIdentifier bundleIdentifier: String) -> [URL] {
        if #available(macOS 12.0, *) {
            return workspace.urlsForApplications(withBundleIdentifier: bundleIdentifier)
        } else {
            return urlForApplication(withBundleIdentifier: bundleIdentifier).map { [$0] } ?? []
        }
    }

    func urlForApplication(toOpen url: URL) -> URL? { workspace.urlForApplication(toOpen: url) }
    func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? {
        return workspace.icon(forFile: path).bitmap(pixelSize: pixelSize)
    }

    func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? {
        return workspace.icon(forFileType: fileExtension).bitmap(pixelSize: pixelSize)
    }

    func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        guard #available(macOS 10.15, *) else { return completion(nil) }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            DispatchQueue.main.async { completion(representation.map { PlatformImage($0.cgImage, scale: scale) }) }
        }
    }

    func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        workspace.recycle(urls, completionHandler: { moved, error in completion?(moved, error) })
    }

    func trash(_ item: URL) throws -> URL? {
        var trashed: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &trashed)
        return trashed as URL?
    }

    func markDownloaded(_ file: URL) {
        var file = URL(fileURLWithPath: file.path)
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Telegram",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineTimeStampKey as String: Date()
        ]
        if let bundle = Bundle.main.bundleIdentifier {
            properties[kLSQuarantineAgentBundleIdentifierKey as String] = bundle
        }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        try? file.setResourceValues(values)
    }

    func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        if #available(macOS 10.15, *) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = activates
            configuration.addsToRecentItems = addsToRecentItems
            workspace.openApplication(at: url, configuration: configuration)
        } else {
            var options: NSWorkspace.LaunchOptions = [.async]
            if !activates {
                options.insert(.withoutActivation)
            }
            if !addsToRecentItems {
                options.insert(.withoutAddingToRecents)
            }
            _ = try? workspace.launchApplication(at: url, options: options, configuration: [:])
        }
    }

    func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier else { return }
        LSSetDefaultHandlerForURLScheme(scheme as CFString, bundleIdentifier as CFString)
    }

    var isScreenLocked: Bool? { MacWorkspace.isScreenLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any]) }

    static func isScreenLocked(session: [String: Any]?) -> Bool {
        guard let session else { return true }
        return (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
    }

    func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        let center = event == .screenDidLock || event == .screenDidUnlock ? distributed : workspace.notificationCenter
        return center.observe([MacWorkspace.name(of: event)], handler)
    }

    static func name(of event: PlatformWorkspaceEvent) -> Notification.Name {
        switch event {
        case .willSleep: return NSWorkspace.willSleepNotification
        case .didWake: return NSWorkspace.didWakeNotification
        case .screensDidSleep: return NSWorkspace.screensDidSleepNotification
        case .screensDidWake: return NSWorkspace.screensDidWakeNotification
        case .sessionDidResignActive: return NSWorkspace.sessionDidResignActiveNotification
        case .sessionDidBecomeActive: return NSWorkspace.sessionDidBecomeActiveNotification
        case .screenDidLock: return Notification.Name("com.apple.screenIsLocked")
        case .screenDidUnlock: return Notification.Name("com.apple.screenIsUnlocked")
        }
    }

    var reduceMotion: Bool { workspace.accessibilityDisplayShouldReduceMotion }
    var reduceTransparency: Bool { workspace.accessibilityDisplayShouldReduceTransparency }
    func textChanged(in element: AnyObject, selection: Bool) { NSAccessibility.post(element: element, notification: selection ? .selectedTextChanged : .valueChanged) }

    func announce(_ text: String) {
        guard voiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    var voiceOverEnabled: Bool { workspace.isVoiceOverEnabled }
    var switchControlEnabled: Bool { workspace.isSwitchControlEnabled }
    func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        workspace.notificationCenter.observe([NSWorkspace.accessibilityDisplayOptionsDidChangeNotification], handler)
    }

    func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        let observations = [
            workspace.observe(\.isVoiceOverEnabled) { _, _ in handler() },
            workspace.observe(\.isSwitchControlEnabled) { _, _ in handler() },
        ]
        return PlatformBlockObservation { observations.forEach { $0.invalidate() } }
    }
}

extension MacWorkspace {
    func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] {
        if let header {
            let inline = Set(children.indices.filter { index in
                guard let frame = (children[index] as? NSAccessibilityProtocol)?.accessibilityFrame() else { return false }
                return frame.height > 0 && frame.height <= header.frame.height + 4 && header.frame.minY...header.frame.maxY ~= frame.midY
            })
            guard !inline.isEmpty else { return header.items + children }
            func x(_ item: Any) -> CGFloat { (item as? NSAccessibilityProtocol)?.accessibilityFrame().minX ?? 0 }
            return (header.items + inline.sorted().map { children[$0] }).sorted { x($0) < x($1) } + children.indices.compactMap { inline.contains($0) ? nil : children[$0] }
        }
        guard Platform.accessibilityTreeEnabled, (2...64).contains(children.count),
              let elements = children as? [NSAccessibilityProtocol] else { return children }
        let panes: Set<NSAccessibility.Role> = [.list, .table, .outline, .scrollArea, .browser, .splitGroup, .init(rawValue: "AXWebArea")]
        let frames = elements.map { $0.accessibilityFrame() }
        let containers = elements.indices.filter { panes.contains(elements[$0].accessibilityRole() ?? .unknown) }
        if !containers.isEmpty {
            var order = Array(elements.indices)
            for i in containers {
                let frame = frames[i].insetBy(dx: -1, dy: -1)
                let headers = order.filter { j in
                    let child = frames[j]
                    return j > i && !containers.contains(j) && !child.isEmpty && child.height <= 80
                        && frame.contains(child) && frames[i].maxY - child.maxY <= 80
                }
                order.removeAll(where: headers.contains)
                if let index = order.firstIndex(of: i) { order.insert(contentsOf: headers, at: index) }
            }
            return order.map { children[$0] }
        }
        guard frames.allSatisfy({ $0.width >= 1 && $0.height >= 1 }), frames.indices.contains(where: { i in
            frames.dropFirst(i + 1).contains {
                $0.minY >= frames[i].maxY + 2 && min($0.maxX, frames[i].maxX) - max($0.minX, frames[i].minX) >= min($0.width, frames[i].width) / 2
            }
        }) else { return children }
        var remaining = frames.indices.sorted { frames[$0].midY > frames[$1].midY }
        var order = [Int]()
        while let first = remaining.first {
            let row = remaining.filter {
                let a = frames[first], b = frames[$0]
                return first == $0 || min(a.maxY, b.maxY) - max(a.minY, b.minY) >= min(a.height, b.height) / 2
            }
            order += row.sorted { (frames[$0].minX, $0) < (frames[$1].minX, $1) }
            remaining.removeAll(where: row.contains)
        }
        return order.map { children[$0] }
    }

    func audit(_ root: AnyObject) -> [String] {
        let controls: Set<NSAccessibility.Role> = [.button, .checkBox, .radioButton, .popUpButton, .menuButton, .link, .slider,
                                                  .incrementor, .disclosureTriangle, .textField, .textArea, .comboBox]
        var visited = Set<ObjectIdentifier>(), issues = [String]()
        func visit(_ node: NSAccessibilityProtocol, _ path: String, _ depth: Int) {
            guard depth < 64, visited.insert(ObjectIdentifier(node as AnyObject)).inserted else { return }
            let role = node.accessibilityRole() ?? .unknown
            let label = node.accessibilityLabel()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = path + String(describing: type(of: node)) + (label.isEmpty ? "" : "(\(label))")
            if node.isAccessibilityElement(), label.isEmpty, node.accessibilityTitle()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                if controls.contains(role) { issues.append("unlabeledControl: " + name) }
                if role == .image { issues.append("unlabeledImage: " + name) }
                if role == .staticText, (node.accessibilityValue() as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                    issues.append("emptyText: " + name)
                }
            }
            guard role != .scrollBar, node.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) else { return }
            for case let child as NSAccessibilityProtocol in node.accessibilityChildren() ?? [] { visit(child, name + " > ", depth + 1) }
        }
        if let element = root as? NSAccessibilityProtocol { visit(element, "", 0) }
        return issues
    }
}
