import ClientNative
import Foundation

private enum HashKind: Int32 {
    case md5
    case sha1
    case sha256
    case sha512

    var length: Int {
        switch self {
        case .md5: return 16
        case .sha1: return 20
        case .sha256: return 32
        case .sha512: return 64
        }
    }
}

private final class RunningHash {
    private let kind: HashKind
    private var state: OpaquePointer?

    init(_ kind: HashKind) {
        self.kind = kind
        self.state = pc_hash_create(kind.rawValue)
    }

    func update(_ data: Data) {
        if let state = self.state {
            pc_hash_update(state, [UInt8](data), data.count)
        }
    }

    func finish() -> Data {
        var result = [UInt8](repeating: 0, count: self.kind.length)
        if let state = self.state {
            pc_hash_finish(state, &result)
            self.state = nil
        }
        return Data(result)
    }

    deinit {
        if let state = self.state {
            pc_hash_finish(state, nil)
        }
    }
}

private func digest(_ kind: HashKind, _ data: Data) -> Data {
    let hash = RunningHash(kind)
    hash.update(data)
    return hash.finish()
}

public func CryptoMD5(_ data: Data) -> Data {
    return digest(.md5, data)
}

public func CryptoSHA1(_ data: Data) -> Data {
    return digest(.sha1, data)
}

public func CryptoSHA256(_ data: Data) -> Data {
    return digest(.sha256, data)
}

public func CryptoSHA512(_ data: Data) -> Data {
    return digest(.sha512, data)
}

public final class IncrementalMD5 {
    private let hash = RunningHash(.md5)

    public init() {
    }

    public func update(_ data: Data) {
        self.hash.update(data)
    }

    public func complete() -> Data {
        return self.hash.finish()
    }
}

public func CryptoAES(_ encrypt: Bool, _ key: Data, _ iv: Data, _ data: Data) -> Data? {
    guard key.count == 32, iv.count == 16, data.count % 16 == 0 else {
        return nil
    }
    var output = [UInt8](repeating: 0, count: data.count)
    guard pc_aes_cbc(encrypt, [UInt8](key), key.count, [UInt8](iv), [UInt8](data), &output, data.count) else {
        return nil
    }
    return Data(output)
}
