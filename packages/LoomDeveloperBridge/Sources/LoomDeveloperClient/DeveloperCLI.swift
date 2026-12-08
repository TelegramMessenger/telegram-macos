import Foundation
import LoomDeveloperBridge

public enum DeveloperCLI {
    public static let usage = """
    loom dev pair --name <name>
    loom dev projects | new <plugin|screen> <name> | open <folder>
    loom dev files <project> | read <project> <path> | write <project> <path> <input-file> | delete <project> <path>
    loom dev run <project> | stop | errors <project> | logs <project> [since] | tree <project> | shot <project> <out.png>
    loom dev docs <query>
    Add --json for machine-readable output and --name to select a paired tool.
    loom mcp [--name <name>]
    """

    public static func run(_ arguments: [String]) -> Int32 {
        let json = arguments.contains("--json")
        var args = arguments.filter { $0 != "--json" }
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
            else { result = try execute(args, client) }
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

    private static func execute(_ args: [String], _ client: DeveloperClient) throws -> Any {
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
