import AppKit
import AssistantStudioLab
import Foundation

let args = CommandLine.arguments
let app = NSApplication.shared

if let index = args.firstIndex(of: "--shot"), index + 1 < args.count {
    app.setActivationPolicy(.accessory)
    do {
        let result = try StudioDeveloperLab.capture(outDir: args[index + 1], actions: Array(args.dropFirst(index + 2)))
        print("captured: \(result.files.joined(separator: ", "))")
        print("export: \(result.exportedPackage.path)")
        print("sheets: \(result.consentSheets.joined(separator: ", "))")
        print("attempts: \(result.attempts.joined(separator: " | "))")
        print("tests: \(result.testCount)")
        exit(0)
    } catch {
        FileHandle.standardError.write("assistant-lab error: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}

app.setActivationPolicy(.regular)
let script = args.firstIndex(of: "--assistant-script").flatMap { i in i + 1 < args.count ? args[i + 1] : nil }
guard let window = StudioDeveloperLab.runInteractive(scriptPath: script) else {
    exit(1)
}
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
app.run()
