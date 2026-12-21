import TelegramCore

public extension MediaReference {
    var userLocation: MediaResourceUserLocation {
        if case let .message(message, _) = self, let peerId = message.id?.peerId {
            return .peer(peerId)
        }
        return .other
    }
}

public extension FileMediaReference {
    var userContentType: MediaResourceUserContentType {
        return .init(file: media)
    }
}

public extension ImageMediaReference {
    var userContentType: MediaResourceUserContentType {
        return .image
    }
}
