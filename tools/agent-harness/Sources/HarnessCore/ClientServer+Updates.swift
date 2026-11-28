import Foundation

extension ClientServer {
    func handleUpdate(_ request: HTTPRequest, path: String, writer: SocketWriter) {
        guard let updates else {
            writer.respondJSON(status: 404, ["error": "updates are not available in this build"])
            return
        }
        switch (request.method, path) {
        case ("GET", "/v1/update/status"):
            writer.respondJSON(status: 200, updates.status)
        case ("POST", "/v1/update/appcast"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let xml = object["xml"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"xml\": <appcast>}"])
                return
            }
            let wanted = updates.appcast(Data(xml.utf8))
            var body = updates.status
            body["wanted"] = wanted?.json ?? NSNull()
            writer.respondJSON(status: 200, body)
        case ("POST", "/v1/update/archive"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let path = object["path"] as? String, !path.isEmpty, let build = (object["build"] as? Int) ?? (object["build"] as? String).flatMap({ Int($0) }) else {
                writer.respondJSON(status: 400, ["error": "expected {\"path\": <archive>, \"build\": <number>}"])
                return
            }
            var isDirectory: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                writer.respondJSON(status: 400, ["error": "no archive at \(path)"])
                return
            }
            guard updates.state.item?.build == build else {
                writer.respondJSON(status: 409, ["error": "no update \(build) was offered"])
                return
            }
            writer.respondJSON(status: 202, ["ok": true, "state": "verifying"])
            DispatchQueue.global(qos: .utility).async {
                _ = updates.archive(at: URL(fileURLWithPath: path), build: build)
            }
        case ("POST", "/v1/update/progress"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let build = (object["build"] as? NSNumber)?.intValue, let current = (object["current"] as? NSNumber)?.int64Value, let total = (object["total"] as? NSNumber)?.int64Value else {
                writer.respondJSON(status: 400, ["error": "expected {\"build\": <number>, \"current\": <bytes>, \"total\": <bytes>}"])
                return
            }
            writer.respondJSON(status: 200, ["ok": updates.downloadProgress(build: build, current: current, total: total)])
        case ("POST", "/v1/update/failed"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let build = (object["build"] as? NSNumber)?.intValue, let error = object["error"] as? String, !error.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"build\": <number>, \"error\": <text>}"])
                return
            }
            writer.respondJSON(status: 200, ["ok": updates.downloadFailed(build: build, message: String(error.prefix(300)))])
        case ("POST", "/v1/update/settings"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let autoInstall = object["autoInstall"] as? Bool else {
                writer.respondJSON(status: 400, ["error": "expected {\"autoInstall\": true | false}"])
                return
            }
            updates.autoInstall = autoInstall
            writer.respondJSON(status: 200, updates.status)
        default:
            writer.respondJSON(status: 404, ["error": "unknown route"])
        }
    }
}
