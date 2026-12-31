#if os(Windows)
import WinSDK
#endif

extension BidirectionalCollection where Element == UInt8 {
    func littleEndian(at offset: Int = 0, count: Int) -> UInt64 {
        dropFirst(offset).prefix(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}

#if os(Windows)
struct WindowsRegistryReader {
    var root = HKEY_CURRENT_USER
    var access = REGSAM(KEY_QUERY_VALUE)

    func openKey(_ path: String) -> HKEY? {
        var key: HKEY?
        guard RegOpenKeyExW(root, Array(path.utf16) + [0], 0, access, &key) == ERROR_SUCCESS else { return nil }
        return key
    }

    func value(_ name: String, at path: String) -> (DWORD, ArraySlice<UInt8>)? {
        guard let key = openKey(path) else { return nil }
        defer { RegCloseKey(key) }
        let wideName = Array(name.utf16) + [0]
        var size: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, nil, nil, &size) == ERROR_SUCCESS,
              size > 0, size <= 65_536 else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        var type: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, &type, &bytes, &size) == ERROR_SUCCESS else { return nil }
        return (type, bytes.prefix(Int(size)))
    }

    func string(_ name: String, at path: String) -> String? {
        guard let (type, bytes) = value(name, at: path),
              type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ),
              bytes.count >= 2 else { return nil }
        let units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes.littleEndian(at: $0, count: 2)) }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }

    func number(_ name: String, at path: String) -> UInt32? {
        guard let (type, bytes) = value(name, at: path),
              type == DWORD(REG_DWORD), bytes.count >= 4 else { return nil }
        return UInt32(bytes.littleEndian(count: 4))
    }
}
#endif
