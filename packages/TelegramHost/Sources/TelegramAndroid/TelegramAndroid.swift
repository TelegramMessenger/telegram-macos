import CLoomHost
import CAndroidProcess
import Foundation
import IsolatedProcess
import LoomDesktop
import PlatformServices
import TelegramStart

@_cdecl("telegram_android_main")
public func telegramAndroidMain() {
    let environment = ProcessInfo.processInfo.environment
    if let app = environment["LOOM_ANDROID_APP"] {
        set_program_path(app + "/Telegram", "Telegram")
    }
    for name in ["TELEGRAM_API_ID", "TELEGRAM_API_HASH"] {
        if let value = Bundle.main.object(forInfoDictionaryKey: name) as? String { setenv(name, value, 1) }
    }
    let files = URL(fileURLWithPath: environment["LOOM_ANDROID_FILES"] ?? NSHomeDirectory())
    let folder = files.appendingPathComponent("accounts")
    var value = [CChar](repeating: 0, count: 92) // PROP_VALUE_MAX
    __system_property_get("debug.telegram.arguments", &value)
    var arguments = String(cString: value).split(separator: " ").map(String.init)
    let isVariable = { (word: String) in word.hasPrefix("TG_") && word.contains("=") }
    for variable in arguments.filter(isVariable) {
        let pair = variable.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        setenv(pair[0], pair[1], 1)
    }
    DispatchQueue.global(qos: .userInitiated).async { _ = NSStringFromClass(NSKeyedArchiver.self) }
    let isSample = arguments.contains("--sample"), usesTestServers = arguments.contains("--test-servers")
    arguments.removeAll { ["--sample", "--test-servers"].contains($0) || isVariable($0) }
    if isSample { _ = NotificationCenter.default.addObserver(forName: Notification.Name("LaunchTimeline.mark"), object: nil, queue: nil) { loom_android_log("mark \($0.object ?? "")") } }
    do {
        let helpers: Set<String> = telegram_android_install_media() ? ["ImageDecodeService", "LottieRenderService"] : []
        let panels = DesktopFilePanels(startOpen: { request, _, panel in
            guard request.canChooseFiles else { return panel.complete(.failed) }
            DispatchQueue.global(qos: .userInitiated).async {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let types = request.allowedFileExtensions ?? request.allowedContentTypeIdentifiers ?? []
                let count = telegram_android_pick_files(folder.path, types.joined(separator: ","), request.allowsMultipleSelection)
                if count < 0 || !panel.isOpen { try? FileManager.default.removeItem(at: folder) }
                guard count > 0 else { return panel.complete(count == 0 ? .cancelled : .failed) }
                let files = (0..<count).compactMap { index in
                    try? FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(String(index)), includingPropertiesForKeys: nil).first
                }
                panel.complete(files.count == count ? .chosen(files) : .failed)
            }
        })
        panels.prefersMediaPicker = true
        panels.choosesFoldersWithFiles = true
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(helpers: helpers), filePanels: panels, input: WindowInput.start(), films: StartFilms.make()))
        let program = try LoomHostProgram(TelegramStart.windowArguments(arguments, keptIn: folder), size: TelegramStart.size)
        let start = try TelegramStart(folder: isSample ? files.appendingPathComponent("sample") : folder, size: program.size, usesTestServers: usesTestServers, warn: { loom_android_log($0) })
        start.start(sample: isSample ? files.appendingPathComponent("sample-media").path : nil)
        _ = try program.run(start.window, title: "Telegram")
        start.finish()
    } catch {
        loom_android_log("\(error)")
    }
}
