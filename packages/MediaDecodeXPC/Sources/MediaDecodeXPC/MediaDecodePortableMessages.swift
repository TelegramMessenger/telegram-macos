import Foundation
import MediaDecodeValidation
import PlatformServices

public extension MediaDecodeNeed {
    func fits(_ size: Int64) -> Bool {
        size > 0 && size <= MediaDecodeLimits.maximumInputBytes && offset >= 0 && offset < size
            && (1 ... Self.maximumBytes).contains(count) && count <= size - offset
    }
}

public enum MediaDecodePortableCommand {
    case session(MediaDecodeCommand)
    case probe(stream: Int64, size: Int64, MediaDecodeCommand)

    public var kind: MediaDecodeCommand.Kind {
        switch self {
        case let .session(command): return command.kind
        case let .probe(_, _, command): return command.kind
        }
    }

    public var data: Data {
        switch self {
        case let .session(command): return command.data
        case let .probe(stream, size, command):
            var writer = IsolatedWriter(capacity: 17)
            writer.put(stream)
            writer.put(size)
            if command == .timing(fragment: true) { writer.put(true) }
            return writer.data
        }
    }

    public init?(_ kind: MediaDecodeCommand.Kind, _ data: Data) {
        guard let command = MediaDecodeCommand.read(kind, data, portable: true) else { return nil }
        self = command
    }
}
