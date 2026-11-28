import AppKit
import HarnessCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var terminationSources: [DispatchSourceSignal] = []
    static let forcedQuitDelay: TimeInterval = 45

    static func terminateFromRunLoop() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppPresence.applyAtLaunch()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppPresence.noteLaunch()
            SettingsTheme.updateScale(NSScreen.main?.backingScaleFactor)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                SettingsWindow.screensChanged()
            }
        }
        for value in [SIGTERM, SIGINT, SIGHUP] {
            signal(value, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: value, queue: .main)
            source.setEventHandler {
                DispatchQueue.global().asyncAfter(deadline: .now() + AppDelegate.forcedQuitDelay) {
                    exit(0)
                }
                AppDelegate.terminateFromRunLoop()
            }
            source.resume()
            terminationSources.append(source)
        }
        Task { @MainActor in
            let controller = HarnessController.shared
            if controller.anotherCopyRunning {
                let me = ProcessInfo.processInfo.processIdentifier
                NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first { $0.processIdentifier != me }?.activate()
                AppDelegate.terminateFromRunLoop()
                return
            }
            StatusBar.shared.install()
            SettingsTheme.applyDockIcon()
            AppPresence.refreshLoginItem(controller)
            if AppPresence.opensWindowAtLaunch(controller) {
                SettingsWindow.show()
            } else if AppPresence.launchedAtLogin {
                controller.harness?.journal.log("app", "opened at login, the window stays closed")
            }
            DictationHUD.shared.prepare()
            DictationController.shared.start()
            if controller.paired && controller.canStart {
                controller.start()
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls where url.scheme == "agent-harness" {
                switch url.host {
                case "connect":
                    HarnessController.shared.connect()
                case "start":
                    HarnessController.shared.ensureRunning()
                case "open":
                    SettingsWindow.route(url.lastPathComponent)
                case "preview":
                    SettingsWindow.show(Section(rawValue: url.lastPathComponent))
                case "install":
                    if let plugin = HarnessPlugins.all.first(where: { $0.id == url.lastPathComponent }) {
                        HarnessController.shared.install(plugin)
                    }
                default:
                    break
                }
            }
            AppPresence.sync(HarnessController.shared)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppPresence.sync(HarnessController.shared)
            AppPresence.refreshLoginItem(HarnessController.shared)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if !flag {
                SettingsWindow.show()
            }
            AppPresence.sync(HarnessController.shared)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            AppPresence.stopKeepingAwake()
            DictationController.shared.stop()
        }
        Task { @MainActor in
            HarnessController.shared.stopForQuit {
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppPresence.stopKeepingAwake()
        }
    }
}

@main
struct AgentHarnessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        unsetenv("MallocSpaceEfficient")
        if CommandLine.arguments.dropFirst().first == MacControl.serveArgument {
            MacControl.serve()
        }
        if CommandLine.arguments.dropFirst().first == MediaWorker.serveArgument {
            MediaWorker.serve()
        }
        MediaWorker.shared.executable = Bundle.main.executableURL
    }

    var body: some Scene {
        MenuBarExtra("Dictator", isInserted: .constant(false)) { //TODOLANG
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L10n.tr("agentHarnessApp.about.dictator")) { //TODOLANG
                    MainActor.assumeIsolated {
                        SettingsAbout.show()
                    }
                }
            }
        }
    }
}
