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
    case probe(stream: Int64, size: Int64, timing: Bool, fragment: Bool = false)

    public var kind: MediaDecodeCommand.Kind {
        switch self {
        case let .session(command): return command.kind
        case let .probe(_, _, timing, _): return timing ? .timing : .metadata
        }
    }

    public var data: Data {
        switch self {
        case let .session(command): return command.data
        case let .probe(stream, size, timing, fragment):
            var writer = IsolatedWriter()
            writer.put(stream)
            writer.put(size)
            if timing && fragment { writer.put(true) }
            return writer.data
        }
    }

    public init?(_ kind: MediaDecodeCommand.Kind, _ data: Data) {
        if kind.takesFile {
            guard let result = IsolatedReader.read(data, { reader in
                let stream = try reader.integer(in: 1 ... Int64.max)
                let size = try reader.integer(in: 1 ... MediaDecodeLimits.maximumInputBytes)
                let fragment = kind == .timing && data.count == 2 * MemoryLayout<Int64>.size + 1
                if fragment { try reader.check(reader.bool()) }
                return Self.probe(stream: stream, size: size, timing: kind == .timing, fragment: fragment)
            }) else { return nil }
            self = result
            return
        }
        guard let command = MediaDecodeCommand(kind, data) else { return nil }
        switch command {
        case .timing, .metadata: return nil
        case let .supply(_, offset, bytes?) where !bytes.isEmpty:
            guard MediaDecodeNeed(offset: offset, count: bytes.count).fits(MediaDecodeLimits.maximumInputBytes) else { return nil }
        case let .seek(_, value, timescale, _):
            guard MediaDecodeLimits.acceptsTime(value: value, timescale: Int64(timescale)) else { return nil }
        default: break
        }
        self = .session(command)
    }
}
