import Foundation
import LoomCompilerXPC

extension TelegramSkins {
    public static var downloaded: ((String) -> (data: Data, signature: Data)?)?
    public static var downloadedIDs: (() -> [String])?
    public static var downloadedProblem: ((String, String) -> Void)?

    static func isOfficial(_ id: String) -> Bool {
        officialBundle.url(forResource: id, withExtension: "tgskin", subdirectory: "OfficialSkins") != nil || downloadedIDs?().contains(id) == true
    }

    static var officialIDs: [String] {
        let bundled = officialBundle.paths(forResourcesOfType: "tgskin", inDirectory: "OfficialSkins").map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        return Array(Set(bundled + (downloadedIDs?() ?? []))).sorted()
    }

    static func downloadedOfficial(_ id: String) -> Data? {
        guard let skin = downloaded?(id) else { return nil }
        guard verify?(skin.data, skin.signature) == true else {
            downloadedProblem?(id, "the official skin signature does not verify")
            return nil
        }
        return skin.data
    }

    public func validateDownloadedOfficial(_ id: String, data: Data, signature: Data) -> String? {
        guard Self.isAvailable, Self.verify?(data, signature) == true else { return "the official skin signature does not verify" }
        guard let folder else { return "skins are not set up in this app" }
        return queue.sync {
            do {
                let compiled = try compileLayers(data, official: true, folder: folder)
                guard compiled.package.manifest.id == id else { return "the package is the \(compiled.package.manifest.id) skin, not \(id)" }
                guard compiled.package.failures.isEmpty else {
                    return "it does not compile against this build: " + compiled.package.failures.keys.sorted().joined(separator: ", ")
                }
                try compiled.package.validate(build: build, contractLimit: LoomSkinPackage.maxOfficialComponents)
                return nil
            } catch {
                return "it does not compile against this build: \(error)"
            }
        }
    }

    public func officialSkinsChanged() {
        DispatchQueue.main.async { [self] in
            guard Self.isAvailable, launched, let package = selected, let folder else { return }
            let id = package.manifest.id
            let digest = Self.digest(package) ?? ""
            let generation = sequence
            queue.async { [self] in
                revalidate(id, digest: digest, stale: true, generation: generation, folder: folder)
            }
        }
    }
}
