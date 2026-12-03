import Cocoa
import Sparkle

let arguments = CommandLine.arguments
let bundle = Bundle(path: arguments[2])!
let fixtureHost = UpdateHost(bundle: bundle)
private final class LifecycleDriver: ExternalUpdateDriver {
    var recovered = false

    override func checkForUpdates(at url: URL!, host: UpdateHost!, domain: String!) {
        if arguments[1] != "fallback-quit" {
            super.checkForUpdates(at: url, host: host, domain: domain)
            return
        }
        guard prepareFeed(at: url, host: host, domain: domain) != nil else { exit(9) }
        recovered = true
        showReady { choice in
            choices.append(choice)
            DispatchQueue.main.async {
                self.showInstallingUpdate(withApplicationTerminated: false, retryTerminatingApplication: {})
            }
        }
    }
}
private let readyDriver = LifecycleDriver(updater: TelegramUpdater())
let item = UpdateAppcast.item(["enclosure": ["url": "https://update-lab.invalid/ready.zip", "sparkle:version": "101", "length": "10"]])!
readyDriver.feedHost = fixtureHost
readyDriver.updateItem = item
driver = readyDriver
var choices: [SPUUserUpdateChoice] = []
readyDriver.showReady { choices.append($0) }
let oldUpdater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: readyDriver, delegate: readyDriver)
if arguments[1] == "fallback-quit" {
    UpdateArchitecture.labResetUniversalOnly()
    readyDriver.feedURL = URL(fileURLWithPath: arguments[3])
    readyDriver.archVariants = ["101": "arm64"]
    readyDriver.abortUpdateWithError(UpdateArchive.failure(.signatureError, "Invalid thin archive"))
    choices.removeAll()
    DispatchQueue.main.async {
        guard readyDriver.recovered else { exit(10) }
        var completed = 0
        guard updateAppIfNeeded(completion: { completed += 1 }) else {
            print("recovered update skipped the quit handoff")
            exit(11)
        }
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                guard choices == [.install], completed == 1 else { exit(12) }
                guard !updateAppIfNeeded(completion: { exit(13) }) else { exit(14) }
                print("recovered archive installed once at quit")
                exit(0)
            }
        }
    }
    RunLoop.main.run()
    exit(15)
}
if arguments[1] == "stale" {
    readyDriver.updater(oldUpdater, didAbortWithError: NSError(domain: "old installer", code: 1004))
} else if arguments[1] == "stage" {
    let staged = ExternalUpdateDriver(updater: TelegramUpdater())
    staged.stagedOver = item
    stagedDriver = staged
    staged.checkForUpdates(at: URL(fileURLWithPath: arguments[3]), host: fixtureHost, domain: nil)
    let deadline = Date().addingTimeInterval(0.5)
    while Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
}
guard choices.isEmpty, case .readyToInstall = stateValue.with({ $0.loadingState }) else {
    print("lost ready installation")
    exit(2)
}
if arguments[1] == "async-quit" {
    var completed = false
    readyDriver.showReady { choice in
        guard choice == .install else { exit(4) }
        DispatchQueue.main.async {
            readyDriver.showInstallingUpdate(withApplicationTerminated: false, retryTerminatingApplication: {})
        }
    }
    DispatchQueue.main.async {
        let started = Date()
        guard updateAppIfNeeded(completion: { completed = true }) else { exit(5) }
        guard Date().timeIntervalSince(started) < 0.1, !completed else { exit(6) }
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                guard completed else { exit(7) }
                print("quit handoff completed without blocking main")
                exit(0)
            }
        }
    }
    RunLoop.main.run()
    exit(8)
}
readyDriver.install(withToolAndRelaunch: false)
let delegate: SPUUpdaterDelegate = readyDriver
guard choices == [.install], delegate.updaterShouldRelaunchApplication?(oldUpdater) != false else {
    print("installation cancelled or vetoed")
    exit(3)
}
print("ready installation preserved")
