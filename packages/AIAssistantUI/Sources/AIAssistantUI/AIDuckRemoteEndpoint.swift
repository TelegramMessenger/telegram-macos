import LocalAgent

extension AIDuckRemoteEndpoint {
    static var current: AIDuckRemoteEndpoint {
        return .dictator
    }

    static let dictator = AIDuckRemoteEndpoint(socketPath: {
        LocalAgentDuckEndpoint.socketPath
    }, isTrusted: { fd in
        LocalAgentDuckEndpoint.isDictator(fd)
    }, watch: { path, changed in
        LocalAgentDuckEndpoint.watch(path, changed: changed)
    })
}
