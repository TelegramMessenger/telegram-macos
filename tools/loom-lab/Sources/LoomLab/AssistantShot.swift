import AssistantStudioLab
import LoomTools

enum AssistantLab {
    static func items(scriptPath: String? = nil) -> [LoomEditorBrowserItem] {
        StudioDeveloperLab.browserItems(scriptPath: scriptPath)
    }
}

enum AssistantShot {
    static func capture(outDir: String, actions: [String]) -> Bool {
        do {
            let result = try StudioDeveloperLab.capture(outDir: outDir, actions: actions)
            print("captured: \(result.files.joined(separator: ", "))")
            print("export: \(result.exportedPackage.path)")
            print("sheets: \(result.consentSheets.joined(separator: ", "))")
            return true
        } catch {
            print("assistant-shot error: \(error)")
            return false
        }
    }
}
