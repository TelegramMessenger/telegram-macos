import TelegramCore

public enum NetworkConnectingStatus: Equatable {
    case core(ConnectionStatus)

    public var text: String {
        switch self {
        case .core(.connecting(proxyAddress: nil, proxyHasConnectionIssues: _)):
            return L.connectionStatus.connecting
        case .core(.connecting):
            return L.connectionStatus.connectingToProxy
        case .core(.waitingForNetwork):
            return L.connectionStatus.waitingForNetwork
        case .core(.updating):
            return L.connectionStatus.updating
        case .core(.online):
            return ""
        }
    }

    public var shouldAddProgress: Bool {
        switch self {
        case .core(.connecting), .core(.waitingForNetwork), .core(.updating):
            return true
        case .core(.online):
            return false
        }
    }
}
