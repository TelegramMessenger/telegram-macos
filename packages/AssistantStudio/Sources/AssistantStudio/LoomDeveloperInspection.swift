#if !APP_STORE
import AppKit
import LoomCompilerXPC
import LoomDeveloperBridge
import LoomPlugins
@_spi(LoomTools) import LoomUI

public enum LoomDeveloperInspection {
    public static func diagnostics(_ files: [String: Data]) -> [[String: Any]] {
        var reports: [[String: Any]] = []
        let errors = LoomDeveloperProjects.checkDocuments(files) { source, path, modules in
            let diagnostics = try LoomCompilerClient.shared.diagnoseDeveloperPlugin(source, sourceID: path, modules: modules)
            reports += diagnostics.map { row in
                var row = row
                if let file = row["file"] as? String, files[file] == nil { row["file"] = path }
                return row
            }
        }
        return errors.map { ["severity": "error", "file": $0.file, "line": $0.line, "column": $0.column, "message": $0.message] } + reports
    }

    public static func preview(_ package: LoomPluginPackage, screenshot: Bool) throws -> [String: Any] {
        let sandbox = try StudioSandbox(package: package)
        let rendering = try sandbox.render(entryID: nil, dark: false, size: CGSize(width: 360, height: 480))
        defer { rendering.session.cancel() }
        if screenshot {
            guard let png = LoomView.withSoftwareSnapshot({ rendering.view.snapshotPNG(scale: 2) }), png.count <= DeveloperWire.fileLimit else {
                throw StudioError("The preview could not be captured within 4 MiB")
            }
            return ["mimeType": "image/png", "base64": png.base64EncodedString()]
        }
        let rows = rendering.view.agentTree(limit: 400).map { row -> [String: Any] in
            ["kind": row["kind"] ?? "", "id": row["id"] ?? "", "text": row["text"] ?? "", "frame": row["frame"] ?? [], "depth": row["depth"] ?? 0]
        }
        return ["elements": rows]
    }
}
#endif
