import Foundation
import Localization
import SwiftSignalKit

public protocol LocalAgentLoomEnvironment: AnyObject {
    func loomTool(_ name: String, _ params: [String: Any]) -> [String: Any]?
}

public extension LocalAgentLoomEnvironment {
    func loomTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let loomActions: Set<String> = ["loom_docs", "loom_strings", "loom_list_screens", "loom_read_screen", "loom_check", "loom_render", "loom_write_screen", "loom_edit_screen", "loom_revert_screen", "loom_read_components", "loom_write_components", "loom_demo", "loom_version", "loom_pending_changes"]

    static let loomToolsWithoutSources: Set<String> = ["loom_docs", "loom_strings", "loom_read_components", "loom_version", "loom_pending_changes"]

    func isApprovedRedo(_ id: String, params: [String: Any]) -> Bool {
        guard params[LocalAgentActionDispatcher.taintedParameter] as? Bool != true else {
            return false
        }
        guard let changes = environment.loomTool("loom_pending_changes", [:])?["changes"] as? [[String: Any]] else {
            return false
        }
        guard let change = changes.first(where: { $0["id"] as? String == id && $0["state"] as? String == "pending" }) else {
            return false
        }
        let request = (LocalAgentActionDispatcher.string(params["request"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let recorded = (change["request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return request.isEmpty || recorded.hasSuffix(request)
    }

    static let maxConfirmationDiff = 3000

    static func confirmationDiff(_ report: [String: Any]) -> String {
        guard let diff = report["diff"] as? String, !diff.isEmpty else {
            return "-"
        }
        guard diff.count > maxConfirmationDiff else {
            return diff
        }
        return String(diff.prefix(maxConfirmationDiff)) + "\n…"
    }

    public static var draftsScreen: ((String) -> Bool)?

    public static func isLockedScreen(_ id: String) -> Bool {
        let prefixes = ["auth.", "passcode.", "proxy.", "recovery.", "settings.appupdate", "settings.privacy", "settings.security", "settings.sessions", "settings.twostep", "settings.passcode", "payments.", "stars.purchase", "wallet."]
        return prefixes.contains { id.hasPrefix($0) }
    }

    func performLoom(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard LocalAgentActionDispatcher.loomActions.contains(action) else {
            return nil
        }
        let run: () -> Result<Any, LocalAgentActionError> = {
            guard var result = self.environment.loomTool(action, params) else {
                return .failure(.failed(L.loomActions.unavailable))
            }
            if result["ok"] as? Bool == false {
                return .failure(.invalid(result["error"] as? String ?? "failed"))
            }
            result["ok"] = nil
            return .success(result)
        }
        let precheck: ([String: Any]) -> Result<[String: Any], LocalAgentActionError> = { args in
            guard let report = self.environment.loomTool("loom_check", args) else {
                return .failure(.failed(L.loomActions.unavailable))
            }
            if let errors = report["errors"] as? [[String: Any]], let first = errors.first {
                return .failure(.invalid("the source does not compile (\(first["line"] ?? "?"):\(first["column"] ?? "?") \(first["message"] ?? "")); fix it with loom_check before asking the user"))
            }
            if let contract = report["contract"] as? String {
                return .failure(.invalid("the screen breaks its contract: \(contract)"))
            }
            if report["ok"] as? Bool == false {
                return .failure(.invalid(report["error"] as? String ?? "check failed"))
            }
            return .success(report)
        }
        let confirmation: LocalAgentConfirmation
        switch action {
        case "loom_write_screen", "loom_edit_screen":
            let edits = action == "loom_edit_screen"
            guard let id = LocalAgentActionDispatcher.string(params["id"]) else {
                return .failure(.invalid(edits ? "pass id and edits; read the screen with loom_read_screen first" : "pass id and source; check them with loom_check first"))
            }
            var check: [String: Any] = ["id": id]
            if edits {
                guard let list = params["edits"] as? [[String: Any]], !list.isEmpty else {
                    return .failure(.invalid("pass edits as a list of {\"old\": text, \"new\": text}; read the screen with loom_read_screen first"))
                }
                check["edits"] = list
            } else {
                guard let source = LocalAgentActionDispatcher.string(params["source"]) else {
                    return .failure(.invalid("pass id and source; check them with loom_check first"))
                }
                check["source"] = source
            }
            if LocalAgentActionDispatcher.isLockedScreen(id) {
                return .failure(.invalid("\(id) is a locked screen: sign-in, passcode, proxy, recovery, payments and privacy screens can't be changed"))
            }
            if edits, params["dry_run"] as? Bool == true {
                return run()
            }
            if params["apply"] as? Bool != true, LocalAgentActionDispatcher.draftsScreen?(id) == true {
                return run()
            }
            let report: [String: Any]
            switch precheck(check) {
            case let .success(value):
                report = value
            case let .failure(problem):
                return .failure(problem)
            }
            if isApprovedRedo(id, params: params) {
                return run()
            }
            if params["_quiet"] as? Bool == true {
                return .failure(.wouldAsk)
            }
            let tainted = params[LocalAgentActionDispatcher.taintedParameter] as? Bool == true
            let text = tainted ? L.loomActions.changeScreenOutsideInfo(id, LocalAgentActionDispatcher.confirmationDiff(report)) : L.loomActions.changeScreenInfo(id)
            let card = LocalAgentConfirmation(title: L.loomActions.changeInterface, text: text, actionTitle: L.loomActions.apply)
            return confirmIfNeeded(.confirm, card).flatMap(run)
        case "loom_revert_screen":
            guard let id = LocalAgentActionDispatcher.string(params["id"]) else {
                return .failure(.invalid("pass id"))
            }
            confirmation = LocalAgentConfirmation(title: L.loomActions.changeInterface, text: L.loomActions.revertScreenInfo(id), actionTitle: L.loomActions.apply)
        case "loom_write_components":
            guard let source = LocalAgentActionDispatcher.string(params["source"]) else {
                return .failure(.invalid("pass source with component declarations"))
            }
            if case let .failure(problem) = precheck(["source": source + "\nText(\"\")"]) {
                return .failure(problem)
            }
            confirmation = LocalAgentConfirmation(title: L.loomActions.changeInterface, text: L.loomActions.changeComponentsInfo, actionTitle: L.loomActions.apply)
        default:
            return run()
        }
        return confirmIfNeeded(rule, confirmation).flatMap(run)
    }
}

extension TelegramAgentEnvironment {
    func loomTool(_ name: String, _ params: [String: Any]) -> [String: Any]? {
        guard let hooks = LocalAgentHooks.shared, let hook = hooks.loomTool else {
            return nil
        }
        if Thread.isMainThread {
            return hook(name, params)
        }
        if !LocalAgentActionDispatcher.loomToolsWithoutSources.contains(name), let prepare = hooks.loomPrepare, let problem = TelegramAgentEnvironment.waitForLoomSources(prepare) {
            return ["ok": false, "error": problem]
        }
        var result: [String: Any]?
        DispatchQueue.main.sync {
            result = hook(name, params)
        }
        return result
    }

    static func waitForLoomSources(_ prepare: @escaping (@escaping (String?) -> Void) -> Void, timeout: TimeInterval = 90) -> String? {
        let semaphore = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var problem: String?
        DispatchQueue.main.async {
            prepare { result in
                lock.lock()
                problem = result
                lock.unlock()
                semaphore.signal()
            }
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            return "Telegram is still downloading its screen sources; try again in a minute"
        }
        lock.lock()
        defer { lock.unlock() }
        return problem
    }
}
