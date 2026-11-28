import Cocoa
import Sparkle

private extension ExternalUpdateDriver {
    func fixtureDirectory(_ directory: URL?) { workDirectory = directory }
    func fixtureLocalArchive(_ archive: URL) { localArchive = archive }
}

let mode = CommandLine.arguments[1]
let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let work = root.appendingPathComponent("adapter", isDirectory: true)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
private let candidate = InternalUpdateDriver(updater: TelegramUpdater(), context: AccountContext())
candidate.fixtureDirectory(mode == "store-failure" ? nil : work)
driver = candidate
let item = UpdateAppcast.item(["enclosure": ["url": "https://update-lab.invalid/update.zip", "sparkle:version": "101", "length": "10", "internalUrl": "https://t.me/update_lab_files/1"]])!
candidate.updateItem = item
var samples: [Int] = []
let observation = appUpdateStateSignal.start(next: { state in
    if case let .loading(_, current, _) = state.loadingState { samples.append(current) }
})
var channelFinishHook: (() -> Void)?
var done = false
var stored: URL?
if mode == "http-progress" {
    candidate.showDownloadInitiated(cancellation: {})
    candidate.showDownloadDidReceiveExpectedContentLength(14)
    candidate.showDownloadDidReceiveData(ofLength: 7)
    guard samples == [0, 0, 7] else { fatalError("HTTP progress lost: \(samples)") }
    exit(0)
}
if mode == "borrowed" {
    let source = root.appendingPathComponent("source")
    let copy = try candidate.storeArchive(source, item: item)
    guard copy != source, try Data(contentsOf: copy) == Data(contentsOf: source) else { fatalError("borrowed archive changed") }
    candidate.abortUpdate()
    exit(0)
}
if mode == "queued-abort" {
    channelFinishHook = { candidate.abortUpdate() }
} else if mode == "queued-termination" {
    channelFinishHook = {
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        guard !FileManager.default.fileExists(atPath: work.path),
              (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path).isEmpty) == true else { fatalError("queued export leaked at termination") }
        exit(0)
    }
}
candidate.fetchArchive(item) { result in
    switch result {
    case let .success(url):
        stored = url
        candidate.fixtureLocalArchive(url)
    case .failure:
        guard mode == "store-failure" else { fatalError("unexpected storage failure") }
    }
    done = true
}
let deadline = Date().addingTimeInterval(3)
while (!done && (mode != "queued-abort" || FileManager.default.fileExists(atPath: work.path))) && Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
if mode == "queued-abort" {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    guard !done, (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path).isEmpty) == true else { fatalError("cancelled export leaked or completed") }
    exit(0)
}
guard done else { fatalError("channel download never finished") }
let exportRoot = root.appendingPathComponent("exports")
let exports = (try? FileManager.default.contentsOfDirectory(atPath: exportRoot.path)) ?? []
if mode == "late-progress" {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    guard samples.last == 15 else { fatalError("late channel progress overwrote completion: \(samples)") }
} else if mode == "export" || mode == "store-failure" {
    guard exports.isEmpty else { fatalError("owned channel export leaked: \(exports)") }
    if mode == "export" {
        guard try Data(contentsOf: stored!) == Data("channel archive".utf8) else { fatalError("archive bytes changed") }
    }
} else if mode == "progress" {
    let completed = samples.last!
    candidate.showDownloadInitiated(cancellation: {})
    candidate.showDownloadDidReceiveExpectedContentLength(14)
    candidate.showDownloadDidReceiveData(ofLength: 7)
    candidate.showDownloadDidReceiveData(ofLength: 7)
    guard samples.allSatisfy({ $0 == 0 || $0 == completed }), samples.last == completed,
          !samples.drop(while: { $0 != completed }).contains(0) else { fatalError("channel progress restarted: \(samples)") }
} else {
    switch mode {
    case "abort": candidate.abortUpdate()
    case "failure": candidate.abortUpdateWithError(UpdateArchive.failure(.downloadError, "fixture failure"))
    case "extract": candidate.showDownloadDidStartExtractingUpdate()
    case "termination": NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
    default: fatalError("unknown mode")
    }
    guard !FileManager.default.fileExists(atPath: work.path) else { fatalError("adapter archive directory leaked on \(mode)") }
}
observation.dispose()
print("passed \(mode)")
