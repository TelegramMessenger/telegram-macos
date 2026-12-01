import Cocoa
import Sparkle

private final class MigrationDriver: NSObject, SPUUserDriver, SPUUpdaterDelegate {
    private var updater: SPUUpdater?
    private let host: Bundle
    private let feed: URL
    private let output: URL
    private var finished = false

    private var localArchive: URL? {
        guard let path = ProcessInfo.processInfo.environment["TG_UPDATE_ARCH_LAB_ARCHIVE"] else {
            return nil
        }
        let archive = URL(fileURLWithPath: path).standardizedFileURL
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tg-updater").resolvingSymlinksInPath()
        guard archive.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
              let values = try? archive.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            return nil
        }
        return archive
    }

    init(host: Bundle, feed: URL, output: URL) {
        self.host = host
        self.feed = feed
        self.output = output
    }

    private func report(_ line: String) {
        let previous = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        try? (previous + line + "\n").write(to: output, atomically: true, encoding: .utf8)
    }

    private func finish(_ code: Int32, message: String) {
        guard !finished else {
            return
        }
        finished = true
        report(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            exit(code)
        }
    }

    func start() {
        report("runtime \(Bundle(for: SPUUpdater.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")")
        guard localArchive != nil else {
            finish(2, message: "failed invalid local migration archive")
            return
        }
        let updater = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: self, delegate: self)
        self.updater = updater
        do {
            try updater.start()
            _ = updater.clearFeedURLFromUserDefaults()
            updater.automaticallyChecksForUpdates = false
            updater.automaticallyDownloadsUpdates = false
            updater.checkForUpdates()
        } catch {
            finish(2, message: "failed \(error)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            self?.finish(2, message: "failed migration timed out")
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        return feed.absoluteString
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        return false
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool {
        return false
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        guard item.fileURL?.absoluteString == "https://update-lab.invalid/update.zip" else {
            finish(2, message: "failed unexpected migration archive URL")
            return
        }
        guard let archive = localArchive else {
            finish(2, message: "failed invalid local migration archive")
            return
        }
        request.url = archive
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        finish(2, message: "failed \(error)")
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        return false
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        report("checking")
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        report("found \(appcastItem.versionString)")
        reply(.install)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(2, message: "failed no update: \(error)")
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(2, message: "failed \(error)")
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        report("downloading")
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
    }

    func showDownloadDidStartExtractingUpdate() {
        report("extracting")
    }

    func showExtractionReceivedProgress(_ progress: Double) {
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        report("installer-started")
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        report("installer-started")
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(0, message: "installed")
    }

    func showUpdateInFocus() {
    }

    func dismissUpdateInstallation() {
    }
}

if CommandLine.arguments.last == "--runtime" {
    print(Bundle(for: SPUUpdater.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown")
    exit(0)
}
if CommandLine.arguments.last == "--temporary-root" {
    print(NSTemporaryDirectory())
    exit(0)
}
let environment = ProcessInfo.processInfo.environment
guard let hostPath = environment["TG_UPDATE_ARCH_LAB_HOST"], let host = Bundle(path: hostPath),
      let feedString = environment["TG_UPDATE_ARCH_LAB_FEED"], let feed = URL(string: feedString),
      let output = environment["TG_UPDATE_ARCH_LAB"] else {
    fputs("Missing migration lab host, feed or output\n", stderr)
    exit(2)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let migration = MigrationDriver(host: host, feed: feed, output: URL(fileURLWithPath: output))
DispatchQueue.main.async {
    migration.start()
}
app.run()
