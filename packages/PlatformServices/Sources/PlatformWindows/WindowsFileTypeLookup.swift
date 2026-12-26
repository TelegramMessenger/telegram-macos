import Foundation
#if os(Windows)
import WinSDK
#endif

enum WindowsFileTypeLookup {
    static func mimeType(forExtension ext: String, readValue: (String, String) -> String? = registryString) -> String? {
        guard let ext = normalizedExtension(ext) else { return nil }
        return readValue("Content Type", "." + ext).flatMap(normalizedType)
    }

    static func filenameExtension(forMIMEType type: String, readValue: (String, String) -> String? = registryString) -> String? {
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

    private static func registryString(_ name: String, _ path: String) -> String? {
        #if os(Windows)
        let registry = WindowsRegistryReader(root: HKEY_CLASSES_ROOT, access: REGSAM(KEY_QUERY_VALUE | KEY_WOW64_64KEY))
        guard let (type, bytes) = registry.value(name, at: path),
              type == DWORD(REG_SZ) || type == DWORD(REG_EXPAND_SZ),
              let value = String(bytes: bytes, encoding: .utf16LittleEndian) else { return nil }
        return String(value.prefix { $0 != "\0" })
        #else
        return nil
        #endif
    }
}
