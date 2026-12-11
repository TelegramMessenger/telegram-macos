import Foundation
import LoomDeveloperBridge

public enum DeveloperCLI {
    public static let usage = """
    loom dev pair --name <name>
    loom dev projects | new <plugin|screen> <name> | open <folder>
    loom dev files <project> | read <project> <path> | write <project> <path> <input-file> | delete <project> <path>
    loom dev run <project> | stop | errors <project> | logs <project> [since] | tree <project> | shot <project> <out.png>
    loom dev docs <query>
    loom dev screens | screen current | screen read <id> | screen edit <id> <edits.json> [request] [--dry-run]
    loom dev screen write <id> <input-file> [request] | screen revert <id> | screen history <id>
    loom dev screen undo <id> [steps] | screen redo <id> [steps] | screen goto <id> <version>
    loom dev components | components write <input-file> [request] [--dry-run]
    Add --json for machine-readable output and --name to select a paired tool.
    loom mcp [--name <name>]
    """

    public static func run(_ arguments: [String]) -> Int32 {
        let json = arguments.contains("--json")
        let dryRun = arguments.contains("--dry-run")
        var args = arguments.filter { $0 != "--json" && $0 != "--dry-run" }
        do {
            let client = DeveloperClient()
            if let index = args.firstIndex(of: "--name") {
                guard index + 1 < args.count, DeveloperMethod.validName(args[index + 1]) else { throw usageError }
                client.name = args[index + 1]
                args.removeSubrange(index...index + 1)
            }
            let result: Any
            if args == ["pair"], let name = client.name { result = try client.pair(name) }
            else if args.isEmpty || args == ["--help"] || args == ["help"] { result = usage }
            else { result = try execute(args, client, dryRun: dryRun) }
            if !json, let string = result as? String {
                print(string)
            } else {
                let object = json ? ["ok": true, "result": result] as [String: Any] : result
                let data = try JSONSerialization.data(withJSONObject: object, options: json ? [.fragmentsAllowed] : [.fragmentsAllowed, .prettyPrinted, .sortedKeys])
                FileHandle.standardOutput.write(data + [10])
            }
            return 0
        } catch {
            let message = error.localizedDescription
            if json, let data = try? JSONSerialization.data(withJSONObject: ["ok": false, "error": message]) { FileHandle.standardOutput.write(data + [10]) }
            else { FileHandle.standardError.write(Data((message + "\n").utf8)) }
            return 1
        }
    }

    private static var usageError: DeveloperBridgeError { DeveloperBridgeError("usage", usage) }

    private static func text(_ path: String) throws -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let bytes = try DeveloperDirectory(url.deletingLastPathComponent()).read(url.lastPathComponent, limit: DeveloperWire.screenLimit)
        guard let text = String(data: bytes, encoding: .utf8) else { throw DeveloperBridgeError("invalid_file", "\(path) is not UTF-8 text.") }
        return text
    }

    private static func screen(_ args: [String], dryRun: Bool) throws -> (DeveloperMethod, [String: String])? {
        var params: [String: String] = [:]
        let method: DeveloperMethod
        switch (args.first, args.count) {
        case ("screens", 1): method = .list_screens
        case ("components", 1): method = .read_components
        case ("components", 3), ("components", 4):
            guard args[1] == "write" else { throw usageError }
            method = .write_components
            params["source"] = try text(args[2])
        case ("screen", 2) where args[1] == "current": method = .current_screen
        case ("screen", 3), ("screen", 4), ("screen", 5):
            params["id"] = args[2]
            switch (args[1], args.count) {
            case ("read", 3): method = .read_screen
            case ("revert", 3): method = .revert_screen
            case ("history", 3): method = .history
            case ("undo", 3), ("undo", 4): method = .undo; if args.count == 4 { params["steps"] = args[3] }
            case ("redo", 3), ("redo", 4): method = .redo; if args.count == 4 { params["steps"] = args[3] }
            case ("goto", 4): method = .goto; params["version"] = args[3]
            case ("edit", 4), ("edit", 5): method = .edit_screen; params["edits"] = try text(args[3])
            case ("write", 4), ("write", 5): method = .write_screen; params["source"] = try text(args[3])
            default: throw usageError
            }
        default: return nil
        }
        if [.edit_screen, .write_screen].contains(method), args.count == 5 { params["request"] = args[4] }
        if method == .write_components, args.count == 4 { params["request"] = args[3] }
        if dryRun {
            guard method.optional.contains("dry_run") else { throw usageError }
            params["dry_run"] = "true"
        }
        return (method, params)
    }

    private static func execute(_ args: [String], _ client: DeveloperClient, dryRun: Bool) throws -> Any {
        if let (method, params) = try screen(args, dryRun: dryRun) {
            return try client.call(method, params: params)
        }
        guard !dryRun else { throw usageError }
        var params: [String: String] = [:]
        let method: DeveloperMethod
        switch (args[0], args.count) {
        case ("projects", 1): method = .list_projects
        case ("new", 3): method = .create_project; params = ["kind": args[1], "name": args[2]]
        case ("open", 2): method = .open_folder; params["path"] = URL(fileURLWithPath: args[1]).standardizedFileURL.path
        case ("stop", 1): method = .stop
        case ("docs", 2): method = .docs; params["query"] = args[1]
        case ("files", 2): method = .list_files
        case ("run", 2): method = .run
        case ("errors", 2): method = .diagnostics
        case ("tree", 2): method = .tree
        case ("logs", 2), ("logs", 3): method = .logs; if args.count == 3 { params["since"] = args[2] }
        case ("read", 3): method = .read_file; params["path"] = args[2]
        case ("delete", 3): method = .delete_file; params["path"] = args[2]
        case ("write", 4):
            method = .write_file
            let url = URL(fileURLWithPath: args[3]).standardizedFileURL
            let bytes = try DeveloperDirectory(url.deletingLastPathComponent()).read(url.lastPathComponent)
            params = ["path": args[2], "base64": bytes.base64EncodedString()]
        case ("shot", 3): method = .screenshot
        default: throw usageError
        }
        if method.required.contains("project") { params["project"] = args[1] }
        let result = try client.call(method, params: params)
        if method == .screenshot {
            guard let fields = result as? [String: Any], let encoded = fields["base64"] as? String,
                  let png = Data(base64Encoded: encoded), png.count <= DeveloperWire.fileLimit,
                  png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw DeveloperBridgeError("invalid_response", "Invalid PNG response.") }
            let url = URL(fileURLWithPath: args[2])
            try png.write(to: url, options: .atomic)
            return ["path": url.path, "bytes": png.count] as [String: Any]
        }
        return result
    }
}
