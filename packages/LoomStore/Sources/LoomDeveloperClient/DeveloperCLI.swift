import Foundation
import LoomDeveloperBridge

public enum DeveloperCLI {
    private static let commands: [String: String] = DeveloperMCP.resource("Commands")
    public static let usage = (["loom dev pair --name <name>"] + commands.keys.sorted().map { command in
        let fields = (commands[command] ?? "").split(separator: " ").dropFirst().map { field in
            field.hasSuffix("?") ? "[\(field.dropLast())]" : "<\(field)>"
        }
        return (["loom dev", command] + fields).joined(separator: " ")
    } + ["Source, edits and base64 take file paths. Add --dry-run to check an edit, --json for JSON and --name to select a paired tool.", "loom mcp [--name <name>]"]).joined(separator: "\n")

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

    static func arguments(_ args: [String], dryRun: Bool) throws -> (DeveloperMethod, [String: String]) {
        guard let first = args.first else { throw usageError }
        let head = first == "screen" || first == "components" && args.count > 1 ? 2 : 1
        guard first.allSatisfy({ !$0.isWhitespace }), let spec = commands[args.prefix(head).joined(separator: " ")] else { throw usageError }
        let words = spec.split(separator: " ").map(String.init)
        let fields = words.dropFirst(), values = args.dropFirst(head)
        guard let method = words.first.flatMap(DeveloperMethod.init(rawValue:)), values.count <= fields.count,
              fields.dropFirst(values.count).allSatisfy({ $0.hasSuffix("?") }) else { throw usageError }
        var params: [String: String] = [:]
        for (field, value) in zip(fields, values) {
            let key = String(field.prefix { $0 != "?" })
            switch key {
            case "output": continue
            case "folder": params["path"] = URL(fileURLWithPath: value).standardizedFileURL.path
            case "source", "edits", "base64":
                let url = URL(fileURLWithPath: value).standardizedFileURL
                let limit = key == "base64" ? DeveloperWire.fileLimit : DeveloperWire.screenLimit
                let bytes = try DeveloperDirectory(url.deletingLastPathComponent()).read(url.lastPathComponent, limit: limit)
                guard let text = key == "base64" ? bytes.base64EncodedString() : String(data: bytes, encoding: .utf8) else { throw DeveloperBridgeError("invalid_file", "\(value) is not UTF-8 text.") }
                params[key] = text
            default: params[key] = value
            }
        }
        if dryRun {
            guard method.optional.contains("dry_run") else { throw usageError }
            params["dry_run"] = "true"
        }
        return (method, params)
    }

    private static func execute(_ args: [String], _ client: DeveloperClient, dryRun: Bool) throws -> Any {
        let (method, params) = try arguments(args, dryRun: dryRun)
        let result = try client.call(method, params: params)
        if method == .design_review {
            return try savedReview(result, id: args[2], folder: args.count == 4 ? args[3] : nil)
        }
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

    static func savedReview(_ result: Any, id: String, folder: String?) throws -> Any {
        guard var review = result as? [String: Any] else { throw DeveloperBridgeError("invalid_response", "Invalid review response.") }
        let images = review.removeValue(forKey: "images") as? [[String: Any]] ?? []
        guard let folder else {
            review["images"] = images.count
            return review
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        var saved: [String] = []
        for image in images {
            let theme = (image["theme"] as? String ?? "").filter { $0.isASCII && $0.isLetter }.lowercased()
            guard let width = image["width"] as? Int, let encoded = image["base64"] as? String, let png = Data(base64Encoded: encoded),
                  png.count <= DeveloperWire.fileLimit, png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]), !theme.isEmpty else {
                throw DeveloperBridgeError("invalid_response", "Invalid PNG response.")
            }
            let url = directory.appendingPathComponent("\(id)-\(theme)-\(width).png")
            try png.write(to: url, options: .atomic)
            saved.append(url.path)
        }
        review["images"] = saved
        return review
    }
}
