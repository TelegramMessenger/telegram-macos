import Foundation

enum WindowsFileTypeLookup {
    static func mimeType(forExtension ext: String, readValue: (String, String) -> String? = WindowsFileTypeRegistry.stringValue) -> String? {
        guard let ext = normalizedExtension(ext) else { return nil }
        return readValue("Content Type", "." + ext).flatMap(normalizedType)
    }

    static func filenameExtension(forMIMEType type: String, readValue: (String, String) -> String? = WindowsFileTypeRegistry.stringValue) -> String? {
        guard let type = normalizedType(type) else { return nil }
        return readValue("Extension", "MIME\\Database\\Content Type\\" + type).flatMap(normalizedExtension)
    }

    private static func normalizedExtension(_ value: String) -> String? {
        let ext = value.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "." }).lowercased()
        guard !ext.isEmpty, !ext.contains(".."), !ext.utf8.contains(where: { "/\\\0".utf8.contains($0) }) else { return nil }
        return ext
    }

    private static func normalizedType(_ value: String) -> String? {
        let type = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = type.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !type.contains(".."), parts.allSatisfy({ part in
            !part.isEmpty && part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || "!#$&^_.+-".utf8.contains($0) }
        }) else { return nil }
        return type
    }
}

#if os(Windows)
import WinSDK
#endif

private enum WindowsFileTypeRegistry {
    private static let maximumValueBytes = 65_536

    static func stringValue(_ name: String, _ path: String) -> String? {
        #if os(Windows)
        var key: HKEY?
        let wide = Array(path.utf16) + [0]
        let access = REGSAM(KEY_QUERY_VALUE | KEY_WOW64_64KEY)
        guard RegOpenKeyExW(HKEY_CLASSES_ROOT, wide, 0, access, &key) == ERROR_SUCCESS, let key else { return nil }
        defer { RegCloseKey(key) }
        let wideName = Array(name.utf16) + [0]
        var type: DWORD = 0
        var size: DWORD = 0
        guard RegQueryValueExW(key, wideName, nil, &type, nil, &size) == ERROR_SUCCESS,
              size > 0, Int(size) <= Self.maximumValueBytes else { return nil }
        var bytes = [UInt8](repeating: 0, count: Int(size))
        var actual = size
        guard RegQueryValueExW(key, wideName, nil, &type, &bytes, &actual) == ERROR_SUCCESS,
              type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ),
              let value = String(bytes: bytes.prefix(Int(actual)), encoding: .utf16LittleEndian) else { return nil }
        return String(value.prefix { $0 != "\0" })
        #else
        return nil
        #endif
    }
}
