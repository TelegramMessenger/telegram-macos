import Foundation

public enum PlatformFileComponent {
    public static let illegalFileNameScalars = Set("<>:\"/\\|?*".unicodeScalars)

    public static let reservedDeviceNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    ]

    public static let maximumUTF8Bytes = 255

    public static func sanitized(_ raw: String) -> String {
        var cleaned = String(raw.map { character -> Character in
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || illegalFileNameScalars.contains($0) }) {
                return "_"
            }
            return character
        })
        while let last = cleaned.last, last == " " || last == "." {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return cleaned }
        var stem = cleaned.unicodeScalars.prefix { $0 != "." }
        while stem.last == " " { stem.removeLast() }
        if reservedDeviceNames.contains(String(stem).uppercased()) {
            cleaned = "_" + cleaned
        }
        return cleaned
    }

    public static func truncatedToFit(_ fileName: String, reservingBytes reserve: Int = 0) -> String {
        let budget = maximumUTF8Bytes - reserve
        guard budget > 0, fileName.utf8.count > budget else { return fileName }
        let ext = (fileName as NSString).pathExtension
        let stem = ext.isEmpty ? fileName : String(fileName.dropLast(ext.count + 1))
        var truncated = stem
        while !truncated.isEmpty {
            let total = truncated.utf8.count + (ext.isEmpty ? 0 : ext.utf8.count + 1)
            if total <= budget { break }
            truncated.removeLast()
        }
        if truncated.isEmpty {
            truncated = String(stem.prefix(1))
        }
        return ext.isEmpty ? truncated : truncated + "." + ext
    }
}

public enum PlatformDownloadName {
    public static func fileName(rawName: String, mimeType: String? = nil, fallbackExtension: String? = nil) -> String {
        var cleaned = PlatformFileComponent.sanitized(rawName)
        while cleaned.hasPrefix(".") {
            cleaned = "_" + cleaned.dropFirst()
        }
        let ext = (cleaned as NSString).pathExtension
        if !ext.isEmpty {
            return PlatformFileComponent.truncatedToFit(cleaned)
        }
        let resolved = fallbackExtension ?? mimeType.flatMap { PlatformDownloadName.preferredExtension(for: $0) } ?? ""
        guard !resolved.isEmpty else {
            return PlatformFileComponent.truncatedToFit(cleaned)
        }
        let stem = cleaned.isEmpty ? "download" : cleaned
        return PlatformFileComponent.truncatedToFit(stem + "." + resolved)
    }

    public static func preferredExtension(for mimeType: String) -> String? {
        let table: [String: String] = [
            "image/jpeg": "jpg", "image/png": "png", "image/gif": "gif", "image/webp": "webp",
            "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm",
            "audio/mpeg": "mp3", "audio/ogg": "ogg", "audio/mp4": "m4a", "audio/flac": "flac",
            "application/pdf": "pdf", "application/zip": "zip",
            "text/plain": "txt",
        ]
        return table[mimeType.lowercased()]
    }

    public static func collisionCandidates(_ fileName: String) -> AnySequence<String> {
        AnySequence {
            var index = -1
            let ext = (fileName as NSString).pathExtension
            let stem = ext.isEmpty ? fileName : String(fileName.dropLast(ext.count + 1))
            return AnyIterator {
                index += 1
                if index == 0 {
                    return PlatformFileComponent.truncatedToFit(fileName)
                }
                let suffix = " (\(index))"
                let extBytes = ext.isEmpty ? 0 : ext.utf8.count + 1
                let fitted = PlatformFileComponent.truncatedToFit(stem, reservingBytes: suffix.utf8.count + extBytes)
                return ext.isEmpty ? fitted + suffix : fitted + suffix + "." + ext
            }
        }
    }

    public static func resolveCopy(preferred: String, exists: (String) -> Bool, copy: (String) throws -> Void) -> String? {
        var attempts = 0
        for candidate in collisionCandidates((preferred as NSString).lastPathComponent) {
            attempts += 1
            if attempts > 10_000 { return nil }
            let directory = (preferred as NSString).deletingLastPathComponent
            let fullPath = directory.isEmpty ? candidate : (directory as NSString).appendingPathComponent(candidate)
            if !exists(fullPath) {
                do {
                    try copy(fullPath)
                    return fullPath
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    continue
                } catch {
                    return nil
                }
            }
        }
        return nil
    }
}
