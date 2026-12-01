import Foundation

extension ClientServer {
    func handleDictation(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        guard DictationRoute.handles(request.path) else {
            return false
        }
        guard let dictation else {
            writer.respondJSON(status: 404, ["error": "dictation is not available"])
            return true
        }
        let (status, body) = dictation.respond(method: request.method, path: request.path, body: request.body)
        writer.respondJSON(status: status, body)
        return true
    }
}
