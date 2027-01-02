import Foundation
import LoomCompilerCore
import LoomCompilerXPC
import LoomCore
import LoomTelegram
import LoomUI

enum SkinPages {
    static let usage = """
    Usage: loomc-telegram skin-pages <skin.compiled> <folder of the built app> <pages folder>
    Compiles the pages in the app's bundles with the components of an official skin from skin-check --emit, the way the app does after \
    a person picks the skin. The app opens the pages folder at its first start and never writes to it.
    """

    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 3 else {
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            return 2
        }
        do {
            let urls = arguments.map { URL(fileURLWithPath: $0).standardizedFileURL }
            let (package, build) = try compiled(Data(contentsOf: urls[0]))
            let summary = try write(package, build: build, screens: screens(in: urls[1]), to: urls[2])
            print("\(package.manifest.id): \(summary.screens) pages, \(summary.compiled) compiled, \(summary.unaffected) unaffected, \(summary.skipped) skipped, \(summary.failed) failed")
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(arguments[0]): \(error)\n".utf8))
            return 1
        }
    }

    static func compiled(_ payload: Data) throws -> (package: LoomSkinPackage, build: String) {
        let length = payload.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard payload.count > 4 + length, let header = try JSONSerialization.jsonObject(with: payload.dropFirst(4).prefix(length)) as? [String: Any],
              let build = header["build"] as? Int else { throw SkinError("not a skin from skin-check --emit") }
        return (try PropertyListDecoder().decode(LoomSkinPackage.self, from: payload.dropFirst(4 + length)), String(build))
    }

    static func screens(in app: URL) throws -> [LoomUserPrelude.Screen] {
        let files = FileManager.default
        let folders = try files.contentsOfDirectory(at: app, includingPropertiesForKeys: nil).filter { ["bundle", "resources"].contains($0.pathExtension) }
            .map { $0.appendingPathComponent("Loom").resolvingSymlinksInPath() }.filter { files.fileExists(atPath: $0.path) }
        return try folders.flatMap { folder -> [LoomUserPrelude.Screen] in
            let modules = LoomModules.fileResolver(root: folder)
            return try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".loomb") }.map { name in
                let id = String(name.dropLast(6)), source = folder.path + "/" + id + ".loom", page = folder.path + "/" + name
                return LoomUserPrelude.Screen(id: id, sourceID: source, modules: modules, page: { files.contents(atPath: page) }) { files.contents(atPath: source) }
            }
        }.sorted { $0.id < $1.id }
    }

    static func write(_ package: LoomSkinPackage, build: String, screens: [LoomUserPrelude.Screen], to folder: URL) throws -> LoomUserPrelude.Summary {
        LoomCompilation.compileEncoded = { source, prelude, libraries, trust, modules, sourceID in
            let output = LoomSourceCompiler.compile(Data(source.utf8), profile: .page, prelude: prelude.map { Data($0.utf8) }, trust: Int32(trust.rawValue), modules: modules,
                                                    sourceID: sourceID, includeTelegramReads: libraries?.libraries["telegram"] != nil)
            guard let bytes = output.bytes else { throw LoomCompilation.Failure(message: output.failure?.message ?? "no document", transient: false) }
            return bytes
        }
        let prelude = package.prelude.map { LoomPreludeText($0) }
        let protectedPrelude = package.protectedPrelude.flatMap { $0 == package.prelude ? prelude : LoomPreludeText($0) }
        let skin = LoomScreenResolver.Skin(preludeText: prelude, protectedPreludeText: protectedPrelude, source: folder.appendingPathComponent(package.manifest.id + ".tgskin"),
                                           isLocked: { LoomScreenResolver.lockedScreen?($0) == true }, isProtected: LoomSkinPolicy.isProtected, replacement: { _ in nil },
                                           failed: { package.failures[$0] != nil }, official: prelude != nil && protectedPrelude === prelude)
        LoomScreenResolver.activeSkin = { skin }
        defer { LoomScreenResolver.activeSkin = nil }
        var resolver = LoomScreenResolver(directory: nil, prelude: LoomPrelude.telegram, signer: LoomUserPrelude.bundledSigner)
        resolver.grantsAppAccess = true
        resolver.libraries = LoomTelegramLibraries.registry()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pages = LoomUserPrelude()
        pages.maxBackground = ProcessInfo.processInfo.activeProcessorCount
        var result: LoomUserPrelude.Summary?
        pages.onWarm = { result = $0 }
        pages.install(resolver: resolver, abi: LoomUserPrelude.bundledABI(build: build), cacheDirectory: folder, servedKey: { _ in "" }, screens: { $0(screens) })
        guard pages.waitUntilIdle(timeout: 1800), let result else { throw SkinError("the pages were not compiled in time") }
        return result
    }
}
