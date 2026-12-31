import Foundation
import TelegramRust

package final class LoomPluginSoundCache {
    let directory: URL

    package init(directory: URL) {
        self.directory = directory
    }

    static func check(_ mode: UInt64, _ bytes: [UInt8]) -> UInt8 {
        var verdict: UInt8 = 1
        _ = telegram_sound_check(mode, bytes, bytes.count, &verdict, 1)
        return verdict
    }

    static func validName(_ value: String) -> Bool {
        (1...200).contains(value.utf8.count) && !value.hasPrefix(".") &&
            value.utf8.allSatisfy { $0 == 0x2d || $0 == 0x2e || $0 == 0x5f || (0x30...0x39).contains($0) || (0x41...0x5a).contains($0) || (0x61...0x7a).contains($0) }
    }

    static func validHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    func folder(_ id: String) -> URL? {
        Self.validName(id) ? directory.appendingPathComponent(id, isDirectory: true) : nil
    }

    func file(_ id: String, hash: String) -> URL? {
        guard Self.validHash(hash) else { return nil }
        return folder(id)?.appendingPathComponent(hash + ".tga1")
    }

    func mapped(_ url: URL) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size <= LoomPluginPackage.maxImportedAudioPayloadBytes,
              let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count == size,
              Self.check(0, [UInt8](data)) == 0 else { return nil }
        return data
    }

    func matching(_ url: URL, _ payload: Data) -> Data? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.intValue == payload.count,
              let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count == payload.count,
              data.prefix(16) == payload.prefix(16) else { return nil }
        return data
    }

    @discardableResult
    func store(_ payload: Data, id: String, hash: String) -> Data {
        guard let url = file(id, hash: hash), let folder = folder(id) else { return payload }
        if let existing = matching(url, payload) { return existing }
        try? FileManager.default.removeItem(at: url)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try payload.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        } catch {
            return payload
        }
        return mapped(url) ?? payload
    }

    package func decoder(id: String, fallback: LoomPluginPackage.DecodeAudio?) -> LoomPluginPackage.DecodeAudio? {
        guard fallback != nil || LoomPluginPackage.isolatedAudioDecoder != nil else { return nil }
        return { [self] data, fileExtension, hash in
            if let url = file(id, hash: hash), let cached = mapped(url) { return cached }
            guard let decode = fallback ?? LoomPluginPackage.isolatedAudioDecoder else {
                throw LoomPluginError.unavailable("Audio decode service is unavailable")
            }
            let payload = try decode(data, fileExtension, hash)
            guard Self.check(0, [UInt8](payload)) == 0 else { throw CocoaError(.fileReadCorruptFile) }
            return store(payload, id: id, hash: hash)
        }
    }

    package func adopt(_ package: LoomPluginPackage) -> LoomPluginPackage {
        let id = package.manifest.id
        guard !package.importedSounds.isEmpty, folder(id) != nil else { return package }
        var sounds: [String: Data] = [:]
        var kept = Set<String>()
        for (name, payload) in package.importedSounds {
            guard let source = package.files["assets/" + name] else {
                sounds[name] = payload
                continue
            }
            let hash = package.manifest.assetHashes?["assets/" + name] ?? LoomPluginPackage.sha256Hex(source)
            kept.insert(hash + ".tga1")
            sounds[name] = store(payload, id: id, hash: hash)
        }
        prune(id, keeping: kept)
        var adopted = package
        adopted.replaceImportedSounds(sounds)
        return adopted
    }

    func prune(_ id: String, keeping names: Set<String>) {
        guard let folder = folder(id),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    package func remove(_ id: String) {
        guard let folder = folder(id), FileManager.default.fileExists(atPath: folder.path) else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
