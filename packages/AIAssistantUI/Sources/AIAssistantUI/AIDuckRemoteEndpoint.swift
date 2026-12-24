import LocalAgent

extension AIDuckRemoteEndpoint {
    static let dictator = AIDuckRemoteEndpoint(socketPath: {
        LocalAgentDuckEndpoint.socketPath
    }, isTrusted: { fd in
        LocalAgentDuckEndpoint.isDictator(fd)
    }, watch: { path, changed in
        LocalAgentDuckEndpoint.watch(path, changed: changed)
    }, makeImage: AIDuckRemote.makeImage)
}

extension AIDuckRemote {
    convenience init(slots: Int = 3, maxInFlight: Int = 2) {
        self.init(slots: slots, maxInFlight: maxInFlight, endpoint: .dictator)
    }
}
