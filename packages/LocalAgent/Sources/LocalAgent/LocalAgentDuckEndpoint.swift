import Foundation

public enum LocalAgentDuckEndpoint {
    public static let socketName = "duck.sock"
    public static let sandboxedSocketName = "agent-duck.sock"

    public static var socketCandidates: [String] {
        return LocalAgentClient.socketCandidates.map { path in
            let directory = (path as NSString).deletingLastPathComponent
            let name = (path as NSString).lastPathComponent == LocalAgentClient.sandboxedSocketName ? sandboxedSocketName : socketName
            return (directory as NSString).appendingPathComponent(name)
        }
    }

    public static var socketPath: String {
        let candidates = socketCandidates
        return candidates.first(where: LocalAgentClient.isSocket) ?? candidates.first ?? ""
    }

    public static func isDictator(_ fd: Int32) -> Bool {
        guard let requirement = LocalAgentClient.serverRequirement else {
            return true
        }
        return LocalAgentPeerTrust.shared.peer(of: fd, satisfies: requirement)
    }

    public static func watch(_ path: String, changed: @escaping () -> Void) -> () -> Void {
        let watcher = LocalAgentSocketWatcher(path: path, changed: changed)
        watcher.start()
        return {
            watcher.cancel()
        }
    }
}
