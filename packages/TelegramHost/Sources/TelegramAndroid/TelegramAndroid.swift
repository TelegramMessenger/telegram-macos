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
    if let app = environment["LOOM_ANDROID_APP"] { set_program_path(app + "/Telegram", "Telegram") }
    DispatchQueue.global(qos: .userInitiated).async { _ = NSStringFromClass(NSKeyedArchiver.self) }
    let files = URL(fileURLWithPath: environment["LOOM_ANDROID_FILES"] ?? NSHomeDirectory())
    #if TELEGRAM_PHONE_LAB
    var arguments = ["--sample"]
    let folder = files.appendingPathComponent("sample"), media = URL(fileURLWithPath: "sample-media")
    #else
    for name in ["TELEGRAM_API_ID", "TELEGRAM_API_HASH"] {
        if let value = Bundle.main.object(forInfoDictionaryKey: name) as? String { setenv(name, value, 1) }
    }
    let folder = files.appendingPathComponent("accounts"), media = files.appendingPathComponent("sample-media")
    var value = [CChar](repeating: 0, count: 92)
    __system_property_get("debug.telegram.arguments", &value)
    var arguments = String(cString: value).split(separator: " ").map(String.init)
    #endif
    let isSample = arguments.contains("--sample"), usesTestServers = arguments.contains("--test-servers")
    arguments.removeAll { ["--sample", "--test-servers"].contains($0) }
    do {
        let helpers: Set<String> = telegram_android_install_media() ? ["ImageDecodeService", "LottieRenderService"] : []
        let panels = DesktopFilePanels(startOpen: { request, _, panel in
            guard request.canChooseFiles else { return panel.complete(.failed) }
            DispatchQueue.global(qos: .userInitiated).async {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                let count = telegram_android_pick_files(folder.path, (request.allowedFileExtensions ?? request.allowedContentTypeIdentifiers ?? []).joined(separator: ","), request.allowsMultipleSelection)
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
        start.start(sample: isSample ? media.path : nil)
        _ = try program.run(start.window, title: "Telegram")
        start.finish()
    } catch { loom_android_log("\(error)") }
}
