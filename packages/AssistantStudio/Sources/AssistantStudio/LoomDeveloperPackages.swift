import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomPlugins

extension LoomDeveloperProjects {
    public convenience init(root: URL) {
        self.init(root: root, metadata: StudioPluginMetadata()) { folder in
            var trashed: NSURL?
            try FileManager.default.trashItem(at: folder, resultingItemURL: &trashed)
            return trashed as URL?
        }
    }

    public static func packageFiles(_ snapshot: [String: Data]) throws -> [String: Data] {
        try packageFiles(snapshot, metadata: StudioPluginMetadata())
    }

    public func exportArchive(_ key: String, compile: LoomPluginPackage.Compile? = nil) throws -> Data {
        guard access(key) != .app else { throw StudioError.denied(Self.appExportRefusal) }
        return try LoomPluginArchive.export(files: try packageFiles(key), compile: compile).archive
    }

    public static func completionData(access: LoomDeveloperAccess, colorTokens: [String] = [], fontStyles: [String] = []) -> LoomCompletionData {
        let declared = access == .app ? LoomPluginLibraries.appDeclarations() : LoomPluginLibraries.declarations()
        let libraries = declared.libraries.values.compactMap { library -> LoomLibrary? in
            let functions = library.functions.filter { $0.sensitive == nil }
            return functions.isEmpty ? nil : LoomLibrary(name: library.name, summary: library.summary, functions: functions)
        }.sorted { $0.name < $1.name }
        var data = LoomCompletionData(colorTokens: colorTokens, fontStyles: fontStyles, libraries: libraries, trust: access.trust)
        LoomPluginEditor.addReference(to: &data)
        return data
    }

    public static var manifestCompletions: [LoomCompletionItem] {
        StudioManifestForm.catalog.map { LoomCompletionItem(label: $0.id, insert: $0.id, detail: "permission", kind: .value, summary: $0.summary) }
            + LoomPluginPoint.allCases.map { LoomCompletionItem(label: $0.rawValue, insert: $0.rawValue, detail: "extension point", kind: .enumCase) }
    }

    public static func diagnose(_ files: [String: Data], compile: LoomPluginPackage.Compile) -> [LoomDeveloperDiagnostic] {
        checkDocuments(files) { source, path, modules in _ = try compile(source, path, modules) }
    }

    static func checkDocuments(_ files: [String: Data], check: (String, String, @escaping LoomModuleResolver) throws -> Void) -> [LoomDeveloperDiagnostic] {
        checkDocuments(files, metadata: StudioPluginMetadata(), problems: { StudioManifestForm(object: $0).problems }, check: check)
    }
}
