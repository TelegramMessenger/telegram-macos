import Cocoa
import Sparkle

if CommandLine.arguments.last == "--temporary-root" {
    print(NSTemporaryDirectory())
    exit(0)
}

let checkEnvironment = ProcessInfo.processInfo.environment
var uiStates: [String] = []
let uiObservation = appUpdateStateSignal.start(next: { state in
    guard let path = checkEnvironment["TG_UPDATE_ARCH_LAB"] else { return }
    let name: String
    switch state.loadingState {
    case .nonInited: return
    case .initializing: name = "initializing"
    case .hasUpdate: name = "hasUpdate"
    case .loading: name = "loading"
    case .unarchiving: name = "unarchiving"
    case .readyToInstall: name = "readyToInstall"
    case .installing: name = "installing"
    case .uptodate: name = "uptodate"
    case .failed: name = "failed"
    }
    if uiStates.last != name {
        uiStates.append(name)
        try? JSONSerialization.data(withJSONObject: uiStates).write(to: URL(fileURLWithPath: path + ".ui.json"), options: .atomic)
    }
})
if let hostPath = checkEnvironment["TG_SIGNING_CHECK_HOST"], let appPath = checkEnvironment["TG_SIGNING_CHECK_APP"], let hostBundle = Bundle(path: hostPath) {
    let start = Date()
    let problem = UpdateArchive.bundleProblem(app: appPath, host: UpdateHost(bundle: hostBundle))
    print((problem ?? "accepted") + String(format: " (%.1f s)", Date().timeIntervalSince(start)))
    exit(0)
}
if UpdateArchitectureLab.runIfRequested() {
    exit(0)
}
print("TG_UPDATE_ARCH_LAB is not set")
exit(1)
