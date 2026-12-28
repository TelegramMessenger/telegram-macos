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
    DispatchQueue.global(qos: .userInitiated).async { _ = NSStringFromClass(NSKeyedArchiver.self) }
    let files = URL(fileURLWithPath: environment["LOOM_ANDROID_FILES"] ?? NSHomeDirectory())
    let folder = files.appendingPathComponent("accounts")
    var arguments = launchArguments().split(separator: " ").map(String.init)
    let isSample = arguments.contains("--sample"), usesTestServers = arguments.contains("--test-servers")
    arguments.removeAll { ["--sample", "--test-servers"].contains($0) }
    do {
        let helpers: Set<String> = telegram_android_install_media() ? ["ImageDecodeService", "LottieRenderService"] : []
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(helpers: helpers), input: WindowInput.start(), films: StartFilms.make()))
        let program = try LoomHostProgram(TelegramStart.windowArguments(arguments, keptIn: folder), size: TelegramStart.size)
        let start = try TelegramStart(folder: isSample ? files.appendingPathComponent("sample") : folder, size: program.size, usesTestServers: usesTestServers, warn: report)
        start.start(sample: isSample ? files.appendingPathComponent("sample-media").path : nil)
        _ = try program.run(start.window, title: "Telegram")
        start.finish()
    } catch {
        report("\(error)")
    }
}

private func launchArguments() -> String {
    let longestProperty = 92
    var value = [CChar](repeating: 0, count: longestProperty)
    __system_property_get("debug.telegram.arguments", &value)
    return String(cString: value)
}

private func report(_ message: String) { loom_android_log(message) }
