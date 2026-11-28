import CryptoKit
import Foundation

public enum MiniAppTemplate {
    public static let staticFiles = ["index.html", "loader.js"]
    public static let ownerModule = "lib/owner"
    public static let specModule = "lib/spec"
    public static let uiModule = "lib/ui"
    public static let schemaModule = "schema"
    public static let generatedPaths: Set<String> = ["tgcloud/schema.js", "tgcloud/lib/spec.js"]

    public static let files: [String: String] = {
        guard let setup = PluginLibrary.builtIn.first(where: { $0.id == GuestMiniApps.pluginId })?.setup,
              let pattern = try? NSRegularExpression(pattern: #"^cat > "\$t/([^"]+)" <<'TGAPP_EOF'\n([\s\S]*?)\nTGAPP_EOF$"#, options: [.anchorsMatchLines]) else {
            return [:]
        }
        let text = setup as NSString
        var files: [String: String] = [:]
        for match in pattern.matches(in: setup, range: NSRange(location: 0, length: text.length)) {
            files[text.substring(with: match.range(at: 1))] = text.substring(with: match.range(at: 2)) + "\n"
        }
        return files
    }()

    public static var guardSource: String? { files["tgcloud/lib/guard.js"] }

    public static var codeModules: [String: String] {
        var modules: [String: String] = [:]
        for (path, source) in files where path.hasPrefix("tgcloud/") && path.hasSuffix(".js") && !generatedPaths.contains(path) {
            modules[String(path.dropFirst("tgcloud/".count).dropLast(".js".count))] = source
        }
        return modules
    }

    public static func ownerSource(_ owner: Int64) -> String {
        return "export const OWNER_ID = \(owner);\n"
    }

    public static func staticSource(_ name: String) -> String? {
        return files["web/" + name]
    }

    public static func sha256(_ data: Data) -> String {
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static var staticHashes: [String: String] {
        var hashes: [String: String] = [:]
        for name in staticFiles {
            if let source = staticSource(name) {
                hashes[name] = sha256(Data(source.utf8))
            }
        }
        return hashes
    }

    static func normalized(_ source: String) -> String {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n")
        while let last = text.last, last.isWhitespace {
            text.removeLast()
        }
        return text
    }

    static func count(_ expression: NSRegularExpression, _ text: String) -> Int {
        return expression.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    static let tokenShapes: [(NSRegularExpression, String)] = [
        (#"\b[0-9]{5,16}:[A-Za-z0-9_-]{30,64}\b"#, "a Telegram bot token"),
        (#"\bapp[0-9]{1,20}:[A-Za-z0-9_-]{16,}"#, "a Serverless CLI token"),
        (#"\bghp_[A-Za-z0-9]{20,}"#, "a GitHub token"),
        (#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, "a GitHub token"),
        (#"\bsk-[A-Za-z0-9_-]{20,}"#, "an API key"),
        (#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, "a Slack token"),
        (#"\bAKIA[0-9A-Z]{16}\b"#, "an AWS key"),
        (#"\bAIza[0-9A-Za-z_-]{35}"#, "a Google API key"),
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----"#, "a private key")
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    public static func secretProblem(_ name: String, _ text: String, secrets: [String: String]) -> String? {
        for (secret, value) in secrets where value.utf8.count >= SecretVault.minimumRedactedLength {
            if text.contains(value) {
                return "\(name) contains the secret \(secret)"
            }
        }
        for (shape, what) in tokenShapes where count(shape, text) > 0 {
            return "\(name) contains what looks like \(what)"
        }
        return nil
    }

    public static func configProblem(_ config: Any) -> String? {
        guard let object = config as? [String: Any] else {
            return "the static config must be {\"spa\": false}"
        }
        for (key, value) in object {
            switch key {
            case "spa":
                guard let flag = value as? Bool, !flag else {
                    return "the static config must keep spa false"
                }
            case "immutable", "headers", "redirects":
                guard let list = value as? [Any], list.isEmpty else {
                    return "the static config can't set \(key)"
                }
            default:
                return "the static config can't set \(key)"
            }
        }
        return nil
    }

    public static func changeId(_ change: [String: Any]) -> String? {
        guard let kind = change["kind"] as? String, let table = change["table"] as? String else {
            return nil
        }
        if let column = change["column"] as? String {
            return "\(kind):\(table).\(column)"
        }
        if let index = change["index"] as? String {
            return "\(kind):\(table).\(index)"
        }
        return "\(kind):\(table)"
    }

    static func dataModule(_ source: String, prefix: String) -> Result<Any, TelegramBotMiniAppRefusal> {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n")
        while text.hasSuffix("\n") {
            text.removeLast()
        }
        guard text.hasPrefix(prefix), text.hasSuffix(";") else {
            return .failure(TelegramBotMiniAppRefusal("it must be exactly \(prefix)<JSON>;"))
        }
        let json = String(text.dropFirst(prefix.count).dropLast())
        switch StrictJSON.parse(json) {
        case let .success(value):
            return .success(value)
        case let .failure(failure):
            return .failure(TelegramBotMiniAppRefusal("its data isn't strict JSON: \(failure.message)"))
        }
    }

    public static let uiPrefix = "export const UI = "
    public static let specPrefix = "export const SPEC = "
    public static let uiLimit = 1024 * 1024

    public static func ui(_ value: Any) -> Result<(css: String, scripts: [String]), TelegramBotMiniAppRefusal> {
        guard let object = value as? [String: Any], Set(object.keys) == ["css", "scripts"], let css = object["css"] as? String, let list = object["scripts"] as? [Any], (1 ... 64).contains(list.count) else {
            return .failure(TelegramBotMiniAppRefusal("the page must be {\"css\": text, \"scripts\": [text, …]} with 1 to 64 scripts"))
        }
        var scripts: [String] = []
        for item in list {
            guard let script = item as? String else {
                return .failure(TelegramBotMiniAppRefusal("every page script must be text"))
            }
            scripts.append(script)
        }
        guard css.utf8.count + scripts.reduce(0, { $0 + $1.utf8.count }) <= uiLimit else {
            return .failure(TelegramBotMiniAppRefusal("the page is larger than 1 MB"))
        }
        return .success((css, scripts))
    }

    public static func uiSource(css: String, scripts: [String]) -> String {
        return uiPrefix + StrictJSON.serialize(["css": css, "scripts": scripts]) + ";\n"
    }

    public static func modules(owner: Int64, spec: MiniAppSpec, ui: (css: String, scripts: [String])) -> [String: String] {
        var modules = codeModules
        modules[ownerModule] = ownerSource(owner)
        modules[schemaModule] = spec.schemaSource
        modules[specModule] = spec.moduleSource
        modules[uiModule] = uiSource(css: ui.css, scripts: ui.scripts)
        return modules
    }

    public static func projectFiles(owner: Int64, spec: MiniAppSpec) -> [String: String] {
        var files: [String: String] = [:]
        for (name, source) in codeModules {
            files["tgcloud/\(name).js"] = source
        }
        files["tgcloud/lib/owner.js"] = ownerSource(owner)
        files["tgcloud/schema.js"] = spec.schemaSource
        files["tgcloud/lib/spec.js"] = spec.moduleSource
        for path in ["web/index.html", "web/loader.js", "tgcloud.jsonc"] {
            if let source = self.files[path] {
                files[path] = source
            }
        }
        return files
    }
}

public struct MiniAppSpec {
    public static let maximumTables = 20
    public static let maximumColumns = 30
    public static let textLimit = 20000
    public static let defaultText = 1000
    public static let reserved: Set<String> = ["id", "updated_at"]
    static let namePattern = "^[a-z][a-z0-9_]{0,31}$"
    static let safeInteger = 9_007_199_254_740_991

    public let tables: [String: [String: [String: Any]]]

    public var json: [String: Any] {
        return ["tables": tables.mapValues { ["columns": $0] }]
    }

    public var text: String {
        return StrictJSON.serialize(json)
    }

    public var moduleSource: String {
        return MiniAppTemplate.specPrefix + text + ";\n"
    }

    public static func parse(_ text: String) -> Result<MiniAppSpec, TelegramBotMiniAppRefusal> {
        switch StrictJSON.parse(text) {
        case let .success(value):
            return validate(value)
        case let .failure(failure):
            return .failure(TelegramBotMiniAppRefusal("tables.json isn't strict JSON: \(failure.message)"))
        }
    }

    static func refusal(_ message: String) -> Result<MiniAppSpec, TelegramBotMiniAppRefusal> {
        return .failure(TelegramBotMiniAppRefusal(message))
    }

    static func number(_ value: Any?, whole: Bool) -> Any?? {
        guard let value else {
            return .some(nil)
        }
        if value is Bool {
            return nil
        }
        if let integer = value as? Int, abs(integer) <= safeInteger {
            return .some(integer)
        }
        if !whole, let real = value as? Double, real.isFinite {
            return .some(real)
        }
        return nil
    }

    static func double(_ value: Any?) -> Double? {
        if let integer = value as? Int {
            return Double(integer)
        }
        return value as? Double
    }

    public static func validate(_ value: Any) -> Result<MiniAppSpec, TelegramBotMiniAppRefusal> {
        guard let root = value as? [String: Any], Set(root.keys) == ["tables"], let tables = root["tables"] as? [String: Any] else {
            return refusal("tables.json must be {\"tables\": {…}}")
        }
        guard (1 ... maximumTables).contains(tables.count) else {
            return refusal("tables.json needs 1 to \(maximumTables) tables")
        }
        var result: [String: [String: [String: Any]]] = [:]
        for (name, raw) in tables {
            guard name.range(of: namePattern, options: .regularExpression) != nil, !name.hasPrefix("sqlite_") else {
                return refusal("table name \(name.prefix(40)) must be a-z, 0-9 and _, starting with a letter, up to 32 characters")
            }
            guard let table = raw as? [String: Any], Set(table.keys) == ["columns"], let columns = table["columns"] as? [String: Any] else {
                return refusal("table \(name) must be {\"columns\": {…}}")
            }
            guard (1 ... maximumColumns).contains(columns.count) else {
                return refusal("table \(name) needs 1 to \(maximumColumns) columns")
            }
            var normalized: [String: [String: Any]] = [:]
            for (column, rawColumn) in columns {
                guard column.range(of: namePattern, options: .regularExpression) != nil, !reserved.contains(column) else {
                    return refusal("column \(name).\(column.prefix(40)) must be a-z, 0-9 and _, starting with a letter, and not id or updated_at")
                }
                guard let attributes = rawColumn as? [String: Any], Set(attributes.keys).isSubset(of: ["type", "max", "min", "required"]), let type = attributes["type"] as? String else {
                    return refusal("column \(name).\(column) takes only type, max, min and required")
                }
                var entry: [String: Any] = ["type": type]
                if let required = attributes["required"] {
                    guard let flag = required as? Bool else {
                        return refusal("\(name).\(column).required must be true or false")
                    }
                    entry["required"] = flag
                } else {
                    entry["required"] = false
                }
                switch type {
                case "text":
                    guard attributes["min"] == nil else {
                        return refusal("\(name).\(column) is text: use max for its length")
                    }
                    if let max = attributes["max"] {
                        guard let length = max as? Int, !(max is Bool), (1 ... textLimit).contains(length) else {
                            return refusal("\(name).\(column).max must be a whole number from 1 to \(textLimit)")
                        }
                        entry["max"] = length
                    } else {
                        entry["max"] = defaultText
                    }
                case "integer", "real":
                    let whole = type == "integer"
                    guard let minimum = number(attributes["min"], whole: whole), let maximum = number(attributes["max"], whole: whole) else {
                        return refusal("\(name).\(column) min and max must be \(whole ? "whole numbers" : "numbers")")
                    }
                    if let low = double(minimum), let high = double(maximum), low > high {
                        return refusal("\(name).\(column).min is above its max")
                    }
                    if let minimum {
                        entry["min"] = minimum
                    }
                    if let maximum {
                        entry["max"] = maximum
                    }
                case "boolean":
                    guard attributes["min"] == nil, attributes["max"] == nil else {
                        return refusal("\(name).\(column) is boolean: no min or max")
                    }
                default:
                    return refusal("\(name).\(column).type must be text, integer, real or boolean")
                }
                normalized[column] = entry
            }
            result[name] = normalized
        }
        return .success(MiniAppSpec(tables: result))
    }

    public var schemaSource: String {
        let header = "import { table, integer, text, real, boolean } from 'sdk/db';"
        let blocks = tables.keys.sorted().map { name -> String in
            let columns = tables[name] ?? [:]
            var lines = ["  id: integer('id').primaryKey({ autoIncrement: true })"]
            for column in columns.keys.sorted() {
                let attributes = columns[column] ?? [:]
                let type = attributes["type"] as? String ?? "text"
                let required = attributes["required"] as? Bool ?? false
                let zero: String
                switch type {
                case "text": zero = "''"
                case "boolean": zero = "false"
                default: zero = "0"
                }
                lines.append("  \(column): \(type)('\(column)')" + (required ? ".notNull().default(\(zero))" : ""))
            }
            lines.append("  updated_at: integer('updated_at').notNull().default(0)")
            return "export const t_\(name) = table('\(name)', {\n" + lines.joined(separator: ",\n") + "\n});"
        }
        return header + "\n\n" + blocks.joined(separator: "\n\n") + "\n"
    }

    public struct Change: Equatable {
        public let table: String
        public let column: String?
        public let text: String
    }

    public func destructiveChanges(from old: MiniAppSpec?) -> [Change] {
        guard let old else {
            return []
        }
        var changes: [Change] = []
        for table in old.tables.keys.sorted() {
            guard let now = tables[table] else {
                changes.append(Change(table: table, column: nil, text: "drop table \(table)"))
                continue
            }
            let before = old.tables[table] ?? [:]
            for column in before.keys.sorted() {
                guard let after = now[column] else {
                    changes.append(Change(table: table, column: column, text: "drop column \(table).\(column)"))
                    continue
                }
                let was = before[column] ?? [:]
                if was["type"] as? String != after["type"] as? String || was["required"] as? Bool != after["required"] as? Bool {
                    changes.append(Change(table: table, column: column, text: "change column \(table).\(column)"))
                }
            }
        }
        return changes
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public final class ServerlessDeployProxy {
    public struct Reply: Error {
        public let status: Int
        public let body: Data

        public init(status: Int, body: Data) {
            self.status = status
            self.body = body
        }
    }

    public static let routePrefix = "/harness/tgcloud"
    public static let upstream = "https://cloud.telegram.org"
    public static let vmBaseURL = "http://127.0.0.1:8080/harness/tgcloud"
    public static let preparedLifetime: TimeInterval = 3600
    public static let approvalLifetime: TimeInterval = 3600

    public var token: () -> String? = { nil }
    public var access: () -> TelegramBotMiniAppAccess? = { nil }
    public var consented: (TelegramBotMiniAppAccess) -> Bool = { _ in false }
    public var secrets: () -> [String: String] = { [:] }
    public var confirm: (String, String) -> Bool = { _, _ in false }
    public var afterDeploy: () -> Void = {}
    public var send: (_ method: String, _ url: String, _ headers: [String: String], _ body: Data?) -> Reply? = ServerlessDeployProxy.urlSessionSend

    private let journal: Journal
    private let lock = NSLock()
    private var prepared: [String: Date] = [:]

    public init(journal: Journal) {
        self.journal = journal
    }

    public static func appId(token: String) -> String? {
        guard let first = token.split(separator: ":", maxSplits: 1).first.map(String.init), first.range(of: "^app[0-9]{1,20}$", options: .regularExpression) != nil, token.split(separator: ":", maxSplits: 1).count == 2 else {
            return nil
        }
        return first
    }

    public static func blocksEgress(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return host == TelegramBotMiniApp.serverlessAPIHost || host == TelegramBotMiniApp.serverlessDomain || host.hasSuffix("." + TelegramBotMiniApp.serverlessDomain)
    }

    static func envelope(_ status: Int, _ description: String) -> Reply {
        let object: [String: Any] = ["ok": false, "error_code": status, "error_type": "DICTATOR_REFUSED", "description": description]
        return Reply(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    static func urlSessionSend(_ method: String, _ url: String, _ headers: [String: String], _ body: Data?) -> Reply? {
        guard let target = URL(string: url) else {
            return nil
        }
        var request = URLRequest(url: target, timeoutInterval: 120)
        request.httpMethod = method
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        request.httpBody = body
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var reply: Reply?
        session.dataTask(with: request) { data, response, _ in
            if let response = response as? HTTPURLResponse {
                reply = Reply(status: response.statusCode, body: data ?? Data())
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 130)
        return reply
    }

    private func upstream(_ method: String, _ path: String, query: String?, token: String?, body: Data?) -> Reply {
        let suffix = query.map { $0.isEmpty ? "" : "?" + $0 } ?? ""
        var url = ServerlessDeployProxy.upstream + path + suffix
        var headers: [String: String] = [:]
        if let token, let app = ServerlessDeployProxy.appId(token: token) {
            headers["Authorization"] = "Bearer \(token)"
            url = ServerlessDeployProxy.upstream + "/" + app + "/manage" + path + suffix
        }
        if body != nil {
            headers["Content-Type"] = path.hasPrefix("/static/blob/") ? "application/octet-stream" : "application/json"
        }
        guard let reply = send(method, url, headers, body) else {
            return ServerlessDeployProxy.envelope(502, "Dictator couldn't reach Telegram Serverless")
        }
        guard !(300 ..< 400).contains(reply.status) else {
            journal.log("telegram-bot", "Telegram Serverless answered \(method) \(path) with a redirect (\(reply.status)); Dictator doesn't follow redirects with the token")
            return ServerlessDeployProxy.envelope(502, "Telegram Serverless answered with a redirect, which Dictator doesn't follow")
        }
        guard let token, let text = String(data: reply.body, encoding: .utf8), text.contains(token) else {
            return reply
        }
        return Reply(status: reply.status, body: Data(text.replacingOccurrences(of: token, with: "[TGCLOUD_TOKEN]").utf8))
    }

    private func result(_ reply: Reply) -> [String: Any]? {
        guard reply.status == 200, let object = (try? JSONSerialization.jsonObject(with: reply.body)) as? [String: Any], object["ok"] as? Bool == true else {
            return nil
        }
        return object["result"] as? [String: Any]
    }

    static func body(_ object: [String: Any]) -> Data {
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    public func handle(method: String, path: String, query: String?, contentType: String?, body: Data, tainted: Bool) -> Reply {
        let rest = String(path.dropFirst(ServerlessDeployProxy.routePrefix.count))
        if method == "GET", rest == "/capabilities" {
            return upstream("GET", "/capabilities", query: nil, token: nil, body: nil)
        }
        guard let match = rest.range(of: #"^/app[0-9]{1,20}/manage/"#, options: .regularExpression) else {
            return refuse(404, "Dictator passes only Mini App deploys to Telegram Serverless", rest)
        }
        let requested = String(rest[match].dropFirst().split(separator: "/").first ?? "")
        let sub = "/" + String(rest[match.upperBound...])
        guard let token = token(), let app = ServerlessDeployProxy.appId(token: token) else {
            return refuse(409, "The Serverless CLI token isn't stored in Dictator yet. Ask the user for it with request_secret TGCLOUD_TOKEN; it stays on the Mac.", sub)
        }
        guard requested == app else {
            return refuse(403, "Only the paired bot's Serverless app (\(app)) can be deployed from this VM", sub)
        }
        guard let access = access() else {
            return refuse(409, "The Telegram bot isn't connected and paired in Dictator", sub)
        }
        switch (method, sub) {
        case ("GET", "/get"), ("GET", "/migrate"):
            return upstream(method, sub, query: nil, token: token, body: nil)
        case ("POST", "/static/prepare"):
            return prepare(body, token: token)
        case ("PUT", let blob) where blob.hasPrefix("/static/blob/"):
            return upload(String(blob.dropFirst("/static/blob/".count)), query: query, body: body, token: token)
        case ("POST", "/migrate"):
            return migrate(body, token: token)
        case ("POST", "/deploy"):
            return deploy(body, token: token, app: app, access: access, tainted: tainted)
        default:
            return refuse(403, "Dictator doesn't let the VM call \(method) \(sub) on Telegram Serverless: running code, webhook changes and other management calls stay with the owner", sub)
        }
    }

    private func refuse(_ status: Int, _ message: String, _ what: String) -> Reply {
        journal.log("telegram-bot", "refused a Serverless request from the VM (\(what.prefix(80))): \(message)")
        return ServerlessDeployProxy.envelope(status, message)
    }

    private func strict(_ body: Data, _ what: String) -> Result<[String: Any], Reply> {
        switch StrictJSON.object(body) {
        case let .success(object):
            return .success(object)
        case let .failure(failure):
            return .failure(refuse(400, "The request isn't strict JSON (\(failure.message)); Dictator checks exactly what it forwards", what))
        }
    }

    private func prepare(_ body: Data, token: String) -> Reply {
        let object: [String: Any]
        switch strict(body, "/static/prepare") {
        case let .success(value):
            object = value
        case let .failure(reply):
            return reply
        }
        guard Set(object.keys) == ["manifest", "config"], let manifest = object["manifest"] as? [String: Any], let config = object["config"] as? [String: Any] else {
            return refuse(403, "A static prepare carries exactly a manifest and a config", "/static/prepare")
        }
        let expected = MiniAppTemplate.staticHashes
        guard Set(manifest.keys) == Set(MiniAppTemplate.staticFiles), expected.count == MiniAppTemplate.staticFiles.count else {
            return refuse(403, "The public folder may hold only Dictator's index.html and loader.js; the page itself is served to the owner by endpoints/app.js", "/static/prepare")
        }
        var checked: [String: Any] = [:]
        for name in MiniAppTemplate.staticFiles {
            guard let entry = manifest[name] as? [String: Any], Set(entry.keys) == ["hash", "size"], let hash = entry["hash"] as? String, let size = entry["size"] as? Int, !(entry["size"] is Bool), hash == expected[name], size == MiniAppTemplate.staticSource(name)?.utf8.count else {
                return refuse(403, "web/\(name) isn't Dictator's copy; run tgapp deploy, which writes it", "/static/prepare")
            }
            checked[name] = ["hash": hash, "size": size]
        }
        if let problem = MiniAppTemplate.configProblem(config) {
            return refuse(403, problem, "/static/prepare")
        }
        let reply = upstream("POST", "/static/prepare", query: nil, token: token, body: ServerlessDeployProxy.body(["manifest": checked, "config": config]))
        if let hash = result(reply)?["hash"] as? String {
            lock.lock()
            let now = Date()
            prepared = prepared.filter { now.timeIntervalSince($0.value) < ServerlessDeployProxy.preparedLifetime }
            prepared[hash] = now
            lock.unlock()
        }
        return reply
    }

    private func isPrepared(_ bundle: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return prepared[bundle].map { Date().timeIntervalSince($0) < ServerlessDeployProxy.preparedLifetime } ?? false
    }

    private func upload(_ hash: String, query: String?, body: Data, token: String) -> Reply {
        let items = query.flatMap { URLComponents(string: "?" + $0)?.queryItems } ?? []
        let bundle = items.count == 1 && items[0].name == "bundle" ? items[0].value ?? "" : ""
        guard MiniAppTemplate.staticHashes.values.contains(hash), MiniAppTemplate.sha256(body) == hash, bundle.range(of: "^[A-Za-z0-9._~-]{1,200}$", options: .regularExpression) != nil, isPrepared(bundle) else {
            return refuse(403, "Only Dictator's index.html and loader.js can be uploaded, for a bundle Dictator checked", "/static/blob")
        }
        return upstream("PUT", "/static/blob/" + hash, query: "bundle=" + bundle, token: token, body: body)
    }

    private var approvedChanges: [(change: MiniAppSpec.Change, at: Date)] = []

    private func migrate(_ body: Data, token: String) -> Reply {
        let object: [String: Any]
        switch strict(body, "/migrate") {
        case let .success(value):
            object = value
        case let .failure(reply):
            return reply
        }
        if object["dry_run"] != nil {
            guard Set(object.keys) == ["dry_run"], object["dry_run"] as? Bool == true else {
                return refuse(403, "A dry run carries only dry_run: true; a schema of the agent's own would run as code on Telegram's servers", "/migrate")
            }
            return upstream("POST", "/migrate", query: nil, token: token, body: ServerlessDeployProxy.body(["dry_run": true]))
        }
        guard Set(object.keys) == ["apply"], let list = object["apply"] as? [Any], (1 ... 100).contains(list.count) else {
            return refuse(403, "Only safe changes of the deployed schema can be applied (tgapp runs migrate --safe)", "/migrate")
        }
        var apply: [String] = []
        for item in list {
            guard let id = item as? String else {
                return refuse(403, "Change ids are text", "/migrate")
            }
            apply.append(id)
        }
        guard let pending = result(upstream("GET", "/migrate", query: nil, token: token, body: nil))?["db_changes"] as? [[String: Any]] else {
            return refuse(502, "Dictator couldn't read the pending schema changes", "/migrate")
        }
        let safe = Set(pending.filter { $0["status"] as? String == "good" }.compactMap(MiniAppTemplate.changeId))
        guard apply.allSatisfy(safe.contains) else {
            return refuse(403, "Only safe schema changes are applied from the VM; changes that drop or rewrite data are applied by Dictator after the owner approves them", "/migrate")
        }
        return upstream("POST", "/migrate", query: nil, token: token, body: ServerlessDeployProxy.body(["apply": apply]))
    }

    func applyApproved(token: String) {
        lock.lock()
        let now = Date()
        approvedChanges = approvedChanges.filter { now.timeIntervalSince($0.at) < ServerlessDeployProxy.approvalLifetime }
        let approved = approvedChanges.map(\.change)
        lock.unlock()
        guard !approved.isEmpty, let pending = result(upstream("GET", "/migrate", query: nil, token: token, body: nil))?["db_changes"] as? [[String: Any]] else {
            return
        }
        let ids = pending.filter { change in
            guard change["status"] as? String == "warning", let table = change["table"] as? String else {
                return false
            }
            let column = change["column"] as? String
            return approved.contains { $0.table == table && ($0.column == nil || $0.column == column) }
        }.compactMap(MiniAppTemplate.changeId)
        guard !ids.isEmpty else {
            return
        }
        if result(upstream("POST", "/migrate", query: nil, token: token, body: ServerlessDeployProxy.body(["apply": ids]))) != nil {
            journal.log("telegram-bot", "applied \(ids.count) schema changes the owner approved: \(ids.joined(separator: ", "))")
        } else {
            journal.log("telegram-bot", "couldn't apply the schema changes the owner approved")
        }
    }

    private func deploy(_ body: Data, token: String, app: String, access: TelegramBotMiniAppAccess, tainted: Bool) -> Reply {
        guard consented(access) else {
            return refuse(409, "The owner hasn't confirmed Telegram Serverless for this bot yet; call confirm_serverless_ready", "/deploy")
        }
        let object: [String: Any]
        switch strict(body, "/deploy") {
        case let .success(value):
            object = value
        case let .failure(reply):
            return reply
        }
        guard Set(object.keys).isSubset(of: ["manifest", "changed_sources", "static", "expected_revision"]) else {
            return refuse(403, "Dictator passes only modules and the checked static bundle in a deploy", "/deploy")
        }
        var manifest: [String]?
        if let raw = object["manifest"] {
            guard let list = raw as? [Any], list.count <= 200 else {
                return refuse(400, "manifest must be a list of module names", "/deploy")
            }
            var names: [String] = []
            for item in list {
                guard let name = item as? String, !names.contains(name) else {
                    return refuse(400, "manifest must list each module name once", "/deploy")
                }
                names.append(name)
            }
            manifest = names
        }
        var changed: [String: String] = [:]
        if let raw = object["changed_sources"] {
            guard manifest != nil, let sources = raw as? [String: Any] else {
                return refuse(400, "changed_sources needs a manifest and must map module names to sources", "/deploy")
            }
            for (name, source) in sources {
                guard let text = source as? String else {
                    return refuse(400, "every changed source must be text", "/deploy")
                }
                changed[name] = text
            }
            guard Set(changed.keys).isSubset(of: Set(manifest ?? [])) else {
                return refuse(400, "changed sources outside the manifest", "/deploy")
            }
        }
        var expectedRevision: Int?
        if let raw = object["expected_revision"] {
            guard let revision = raw as? Int, !(raw is Bool) else {
                return refuse(400, "expected_revision must be a whole number", "/deploy")
            }
            expectedRevision = revision
        }
        var staticSection: [String: Any]?
        if let raw = object["static"] {
            guard let section = raw as? [String: Any], Set(section.keys) == ["hash"] else {
                return refuse(403, "The static section can only name a bundle Dictator checked", "/deploy")
            }
            if let hash = section["hash"] as? String {
                guard isPrepared(hash) else {
                    return refuse(403, "The static bundle wasn't checked by Dictator", "/deploy")
                }
                staticSection = ["hash": hash]
            } else if let flag = section["hash"] as? Bool, !flag {
                staticSection = ["hash": false]
            } else {
                return refuse(403, "The static section can only name a bundle Dictator checked", "/deploy")
            }
        }
        guard let state = result(upstream("GET", "/get", query: nil, token: token, body: nil)) else {
            return refuse(502, "Dictator couldn't read the deployed modules", "/deploy")
        }
        let current = (state["canonical_modules"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        var modules = current
        if let manifest {
            modules = [:]
            for name in manifest {
                guard let source = changed[name] ?? current[name] else {
                    return refuse(400, "\(name) has no source", "/deploy")
                }
                modules[name] = source
            }
        }
        guard let specSource = modules[MiniAppTemplate.specModule], let uiSource = modules[MiniAppTemplate.uiModule] else {
            return refuse(403, "A deploy carries lib/spec.js and lib/ui.js; run tgapp deploy, which writes them", "/deploy")
        }
        let spec: MiniAppSpec
        switch MiniAppTemplate.dataModule(specSource, prefix: MiniAppTemplate.specPrefix).flatMap(MiniAppSpec.validate) {
        case let .success(value):
            spec = value
        case let .failure(refusal):
            return refuse(403, "lib/spec.js: \(refusal.message)", "/deploy")
        }
        let ui: (css: String, scripts: [String])
        switch MiniAppTemplate.dataModule(uiSource, prefix: MiniAppTemplate.uiPrefix).flatMap(MiniAppTemplate.ui) {
        case let .success(value):
            ui = value
        case let .failure(refusal):
            return refuse(403, "lib/ui.js: \(refusal.message)", "/deploy")
        }
        let generated = MiniAppTemplate.modules(owner: access.owner.userId, spec: spec, ui: ui)
        guard MiniAppTemplate.guardSource != nil, generated.count > 4 else {
            return refuse(500, "Dictator couldn't read its own Mini App template", "/deploy")
        }
        let extra = Set(modules.keys).subtracting(generated.keys).sorted()
        let missing = Set(generated.keys).subtracting(modules.keys).sorted()
        guard extra.isEmpty, missing.isEmpty else {
            return refuse(403, "Dictator writes every server module itself. " + (extra.isEmpty ? "" : "Not Dictator's: \(extra.prefix(6).joined(separator: ", ")). ") + (missing.isEmpty ? "" : "Missing: \(missing.prefix(6).joined(separator: ", ")). ") + "Put the page in ui/ and tables in tables.json, then run tgapp deploy.", "/deploy")
        }
        let different = generated.keys.sorted().filter { $0 != MiniAppTemplate.uiModule && MiniAppTemplate.normalized(modules[$0] ?? "") != MiniAppTemplate.normalized(generated[$0] ?? "") }
        guard different.isEmpty else {
            return refuse(403, "These modules aren't byte for byte what Dictator generates: \(different.prefix(6).joined(separator: ", ")). Only ui/ and tables.json are yours; run tgapp deploy, which writes the rest.", "/deploy")
        }
        let secrets = self.secrets().merging(["TGCLOUD_TOKEN": token, "TELEGRAM_BOT_TOKEN": access.api.token]) { $1 }
        if let problem = MiniAppTemplate.secretProblem("the page", ui.css + "\n" + ui.scripts.joined(separator: "\n"), secrets: secrets) ?? MiniAppTemplate.secretProblem("tables.json", spec.text, secrets: secrets) {
            return refuse(403, "Dictator didn't publish this: \(problem). The page is published: never put keys in it.", "/deploy")
        }
        let old = current[MiniAppTemplate.specModule].flatMap { try? MiniAppTemplate.dataModule($0, prefix: MiniAppTemplate.specPrefix).flatMap(MiniAppSpec.validate).get() }
        let destructive = spec.destructiveChanges(from: old)
        let place = app + "." + TelegramBotMiniApp.serverlessDomain
        let bot = access.botName ?? app
        if !destructive.isEmpty {
            guard confirm(CoreL10n.tr("miniApp.migrate.title"), CoreL10n.tr("miniApp.migrate.text", CoreL10n.argument(bot), CoreL10n.argument(place), CoreL10n.argument(destructive.map(\.text).joined(separator: "; ")))) else {
                return refuse(403, "The owner didn't approve the changes that drop or alter data tables. Keep the columns in tables.json, or ask the owner again.", "/deploy")
            }
            lock.lock()
            approvedChanges += destructive.map { ($0, Date()) }
            lock.unlock()
        } else if tainted {
            let changedNames = changed.keys.sorted().filter { $0 == MiniAppTemplate.uiModule || $0 == MiniAppTemplate.specModule }
            let files = changedNames.isEmpty ? CoreL10n.tr("miniApp.publish.noCode") : changedNames.map { $0 == MiniAppTemplate.uiModule ? "ui/" : "tables.json" }.joined(separator: ", ")
            guard confirm(CoreL10n.tr("miniApp.publish.title"), CoreL10n.tr("miniApp.publish.text", CoreL10n.argument(bot), CoreL10n.argument(place), CoreL10n.argument(files))) else {
                return refuse(403, "The owner didn't approve publishing this update", "/deploy")
            }
        }
        var forwarded: [String: Any] = ["manifest": generated.keys.sorted(), "changed_sources": generated]
        if let staticSection {
            forwarded["static"] = staticSection
        }
        if let expectedRevision {
            forwarded["expected_revision"] = expectedRevision
        }
        let reply = upstream("POST", "/deploy", query: nil, token: token, body: ServerlessDeployProxy.body(forwarded))
        if result(reply) != nil {
            journal.log("telegram-bot", "published a Mini App update to \(app)\(destructive.isEmpty ? "" : " with \(destructive.count) data table changes the owner approved")\(tainted ? " (the owner approved it)" : "")")
            if !destructive.isEmpty {
                applyApproved(token: token)
            }
            afterDeploy()
        }
        return reply
    }
}
