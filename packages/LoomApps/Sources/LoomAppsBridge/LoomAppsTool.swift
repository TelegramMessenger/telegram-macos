import Foundation
import LoomAppsCore
import LoomCompilerXPC
import LoomCore
import LoomTools
import LoomUI

public enum LoomAppsTool {
    private static let compileQueue = DispatchQueue(label: "loomapps.tool.compile", qos: .userInitiated)

    public static func perform(_ name: String, _ params: [String: Any], manager: LoomAppsManager, completion: @escaping ([String: Any]) -> Void) {
        let fail: (String) -> Void = { completion(["ok": false, "error": $0]) }
        let store = manager.store
        let id = params["app"] as? String ?? ""
        if name != "loom_list_apps" && name != "loom_create_app" {
            guard store.exists(id) else { return fail("No app \(id). Create it with loom_create_app.") }
        }
        switch name {
        case "loom_list_apps":
            completion(["apps": store.list().map { describe($0.manifest, approved: $0.approved, manager: manager) }])
        case "loom_create_app":
            do {
                let permissions = (params["permissions"] as? String ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let manifest = try LoomAppManifest(id: id, title: params["title"] as? String ?? "", permissions: permissions)
                var icon: Data?
                if let encoded = params["icon"] as? String {
                    guard let data = Data(base64Encoded: encoded), LoomAppManifest.validIcon(data) else {
                        return fail("icon must be a base64 PNG from 16 to 1024 pixels a side and at most 256 KiB.")
                    }
                    icon = data
                }
                let existed = store.exists(id)
                try store.save(manifest, icon: icon)
                var result = describe(manifest, approved: store.approved(id), manager: manager)
                result["created"] = !existed
                completion(result)
            } catch let failure as LoomAppManifest.Failure {
                fail(message(failure))
            } catch {
                fail(error.localizedDescription)
            }
        case "loom_read_app":
            do {
                let manifest = try store.manifest(id)
                var result = describe(manifest, approved: store.approved(id), manager: manager)
                result["source"] = try store.source(id)
                completion(result)
            } catch {
                fail(error.localizedDescription)
            }
        case "loom_write_app":
            guard let source = params["source"] as? String, LoomAppManifest.validSource(source) else {
                return fail("source must be UTF-8 Loom text up to 256 KiB.")
            }
            check(source, id: id, fix: false, manager: manager) { _, issues, _ in
                let found = issues.map(\.dictionary)
                guard !issues.contains(where: \.isError) else { return completion(["installed": false, "errors": found]) }
                do {
                    try store.writeSource(id, source)
                    manager.sourceChanged(id)
                    completion(["installed": true, "running": manager.isRunning(id), "findings": found])
                } catch {
                    fail(error.localizedDescription)
                }
            }
        case "loom_check":
            do {
                let source = try store.source(id)
                check(source, id: id, fix: params["fix"] as? Bool == true, manager: manager) { text, issues, repaired in
                    completion(["findings": issues.map(\.dictionary), "repaired": repaired.map(\.dictionary), "source": text, "diff": LoomPortableAST.shortDiff(from: source, to: text, name: "main")])
                }
            } catch {
                fail(error.localizedDescription)
            }
        case "loom_run_app":
            manager.run(id) { result in
                switch result {
                case let .success(session):
                    completion(["app": id, "running": true, "pid": Int(session.processIdentifier), "grants": session.grants.sorted()])
                case let .failure(error):
                    fail(error.message)
                }
            }
        case "loom_stop_app":
            manager.stop(id)
            completion(["app": id, "running": false])
        case "loom_inspect_app":
            guard let session = manager.session(id) else { return fail("\(id) isn't running. Start it with loom_run_app.") }
            var options: [String: Value] = [:]
            for key in ["element", "question"] { if let text = params[key] as? String { options[key] = .string(text) } }
            if let tokens = (params["tokens"] as? Int) ?? (params["tokens"] as? String).flatMap(Int.init) { options["tokens"] = .int(tokens) }
            session.probe(options: options) { fields in
                var result: [String: Any] = ["app": id, "log": Array(session.log.suffix(20))]
                if let diagnostic = session.lastDiagnostic { result["error"] = diagnostic.text }
                for (key, value) in fields { result[key] = LoomJSON.boundedObject(value) }
                completion(result)
            }
        default:
            fail("Unknown app tool \(name).")
        }
    }

    private static func check(_ source: String, id: String, fix: Bool, manager: LoomAppsManager, completion: @escaping (String, [LoomCheckIssue], [LoomCheckIssue]) -> Void) {
        let compile = manager.hooks.compile
        compileQueue.async {
            let run: (String) throws -> Void = { text in
                if case let .failure(failure) = compile(text, "app:" + id + "/main.loom") { throw LoomCompilation.Failure(message: failure.message, line: failure.line, column: failure.column) }
            }
            let result = fix ? LoomCheckFix.repair(source, file: "main.loom", compile: run) : (source, LoomCheckFix.findings(source, file: "main.loom", compile: run), [])
            DispatchQueue.main.async { completion(result.0, result.1, result.2) }
        }
    }

    static func describe(_ manifest: LoomAppManifest, approved: Set<String>, manager: LoomAppsManager) -> [String: Any] {
        ["app": manifest.id, "title": manifest.title, "permissions": manifest.permissions,
         "approved": approved.intersection(manifest.permissions).sorted(), "running": manager.isRunning(manifest.id)]
    }

    static func message(_ failure: LoomAppManifest.Failure) -> String {
        switch failure {
        case .invalidID: return "app must be 3 to 48 lowercase letters, digits, dots or dashes, starting with a letter."
        case .invalidTitle: return "title must be 1 to 48 characters on one line."
        case let .unknownPermission(name): return "Unknown permission \(name). Use the telegram.* permissions such as chats.read or messages.read."
        case .tooManyPermissions: return "An app can ask for at most \(LoomAppManifest.maximumPermissions) permissions."
        case .invalidSize: return "The window size is out of range."
        case .invalidManifest: return "The manifest is invalid."
        }
    }

}
