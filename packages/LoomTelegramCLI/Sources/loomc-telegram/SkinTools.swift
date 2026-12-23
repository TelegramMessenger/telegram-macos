import ContentDigest
import Foundation
import LoomCompiler
import LoomCompilerServer
import LoomCompilerXPC
import LoomCore
import LoomTelegram

struct SkinError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum SkinTools {
    typealias Resolved = (chain: [String], composition: LoomSkinComposition, icons: LoomSkinIcons.Result)

    static func chain(_ folder: URL) throws -> [(id: String, object: [String: Any])] {
        var result: [(id: String, object: [String: Any])] = []
        var current: URL? = folder
        while let url = current {
            guard result.count < LoomSkinContracts.maximumChain else { throw SkinError("The extends chain of \(folder.lastPathComponent) is longer than \(LoomSkinContracts.maximumChain)") }
            let object = try LoomSkinFolder.package(LoomSkinFolder.read(url, limit: LoomSkinFolder.maximumFolderBytes))
            guard let manifest = object["manifest"] as? [String: Any], let id = manifest["id"] as? String else { throw SkinError("\(url.path) has no manifest id") }
            guard !result.contains(where: { $0.id == id }) else { throw SkinError("The extends chain of \(folder.lastPathComponent) has a cycle at \(id)") }
            result.insert((id, object), at: 0)
            current = (manifest["extends"] as? String).map { url.deletingLastPathComponent().appendingPathComponent($0) }
        }
        return result
    }

    static func targetPlatform(_ explicit: String? = nil, formFactor explicitFormFactor: String? = nil) -> (platform: String, formFactor: String) {
        let env = ProcessInfo.processInfo.environment
        let platform = explicit ?? env["LOOM_SKIN_PLATFORM"] ?? LoomSkinPlatform.current
        let formFactor = explicitFormFactor ?? env["LOOM_SKIN_FORM_FACTOR"] ?? LoomSkinPlatform.formFactor(for: platform)
        return (platform, formFactor)
    }

    static func declaredPlatforms(_ url: URL) throws -> [String] {
        let data = try layerBytes(url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let manifest = object["manifest"] as? [String: Any] else {
            return [LoomSkinPlatform.current]
        }
        if let list = manifest["platforms"] as? [String] {
            return list
        }
        if let single = manifest["platform"] as? String {
            return single == "any" ? LoomSkinPlatform.all : [single]
        }
        return ["macos"]
    }

    static func resolve(_ directory: String, platform explicitPlatform: String? = nil, formFactor explicitFormFactor: String? = nil) throws -> Resolved {
        let target = targetPlatform(explicitPlatform, formFactor: explicitFormFactor)
        guard LoomSkinPlatform.isPlatform(target.platform), LoomSkinPlatform.isFormFactor(target.formFactor) else {
            throw SkinError("Unsupported target platform \(target.platform) (\(target.formFactor))")
        }
        let precedence = LoomSkinPlatform.precedence(platform: target.platform, formFactor: target.formFactor)
        let layers = try chain(URL(fileURLWithPath: directory))
        var style: [String: Any] = [:]
        var resolvedLayers = [LoomSkinLayer]()
        var resolvedIcons = [LoomSkinIcons.Layer]()
        for layer in layers {
            let variants = layer.object["variants"] as? [String: [String: Any]] ?? [:]
            style = LoomSkinCascade.merge(style, layer.object["style"] as? [String: Any] ?? [:])
            var components = layer.object["components"] as? [String: String] ?? [:]
            var icons = layer.object["icons"] as? [String: String] ?? [:]
            for key in precedence {
                guard let variant = variants[key] else { continue }
                style = LoomSkinCascade.merge(style, variant["style"] as? [String: Any] ?? [:])
                for (name, text) in variant["components"] as? [String: String] ?? [:] { components[name] = text }
                for (name, svg) in variant["icons"] as? [String: String] ?? [:] { icons[name] = svg }
            }
            let manifest = layer.object["manifest"] as? [String: Any] ?? [:]
            resolvedLayers.append(LoomSkinLayer(id: layer.id, official: true, components: components,
                                                versions: (manifest["contracts"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Int }))
            resolvedIcons.append(LoomSkinIcons.Layer(id: layer.id, official: true, icons: icons))
        }
        let tokens = (style["tokens"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Int }
        let composition = try LoomCompileService.composeSkin(resolvedLayers, prelude: LoomPrelude.styled(tokens: tokens), checking: true)
        let icons = try LoomSkinIcons.compile(resolvedIcons)
        return (chain: layers.map(\.id), composition: composition, icons: icons)
    }

    static func profile(_ directory: String) throws -> LoomHostProfile {
        let resolved = try resolve(directory)
        if !resolved.composition.failures.isEmpty {
            let lines = resolved.composition.failures.keys.sorted().map { "skin \(directory): \($0): \(resolved.composition.failures[$0] ?? "")" }
            FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
            if ProcessInfo.processInfo.environment["LOOM_SKIN_STRICT"] == "1" { throw SkinError("The skin has failing components") }
        }
        let host = LoomHostProfile.telegram
        let protected = ProcessInfo.processInfo.environment["LOOM_SKIN_PROTECTED"] == "1"
        let text = protected ? resolved.composition.protectedPrelude ?? LoomPrelude.telegram : resolved.composition.prelude
        let icons = protected ? nil : resolved.icons.table.map { Data($0) }
        var profile = LoomHostProfile(name: host.name, prelude: { text }, preludeDocs: { host.preludeDocs }, docs: host.docs, libraries: { host.libraries() }, tooling: host.tooling, iconTable: icons)
        (profile.referencePrelude, profile.previewContracts, profile.contractNames) = (host.referencePrelude, host.previewContracts, host.contractNames)
        if !protected { profile.skinImplementations = resolved.composition.implementations }
        return profile
    }

    static func report(_ directory: String) throws {
        let resolved = try resolve(directory)
        let failures = resolved.composition.failures.merging(resolved.icons.failures) { $1 }
        let report: [String: Any] = ["chain": resolved.chain, "failures": failures,
                                     "implementations": resolved.composition.implementations,
                                     "icons": resolved.icons.names,
                                     "protected": resolved.composition.protectedPrelude != nil]
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]))
        FileHandle.standardOutput.write(Data("\n".utf8))
        if !failures.isEmpty { exit(1) }
    }

    static let checkUsage = """
    Usage: loom skin-check <skin folder or .tgskin> [--user] [--build <number>] [--platform <name>] [--form-factor <desktop|mobile>] [--emit <file>]
    Compiles the skin the way the app does when it opens it: the skin compiler service, then the app's validation of its reply. \
    Parents named by extends come from <id>.tgskin or <id>/ next to the input. The skin and its parents count as official skins; \
    --user checks the skin with the limits of an imported one. The build defaults to CFBundleVersion in Telegram-Mac/Info.plist. \
    Without --platform, validates every platform declared in manifest.platforms (or manifest.platform). \
    --emit writes the compiled official skin in the form the app restores at launch from OfficialSkins/<id>.compiled; it needs a .tgskin \
    with its parents as .tgskin files next to it. Exits 1 when the app would refuse the skin or skip any of its components or icons.
    """

    static func check(_ arguments: [String]) -> Int32 {
        var path: String?
        var user = false
        var build: Int?
        var emit: String?
        var platform: String?
        var formFactor: String?
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--user": user = true
            case "--emit":
                guard let value = rest.popFirst() else { return usage() }
                emit = value
            case "--build":
                guard let value = rest.popFirst().flatMap(Int.init) else { return usage() }
                build = value
            case "--platform":
                guard let value = rest.popFirst() else { return usage() }
                platform = value
            case "--form-factor":
                guard let value = rest.popFirst() else { return usage() }
                formFactor = value
            default:
                guard path == nil, !argument.hasPrefix("-") else { return usage() }
                path = argument
            }
        }
        guard let path else { return usage() }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        do {
            guard let build = build ?? appBuild(near: url) else { throw SkinError("Pass --build: no Telegram-Mac/Info.plist above \(path) or the current folder") }
            let platforms = try platform.map { [$0] } ?? declaredPlatforms(url)
            guard !platforms.isEmpty else { throw SkinError("Declare at least one platform in manifest.platforms") }
            let emitPlatform = platform ?? (platforms.contains(LoomSkinPlatform.current) ? LoomSkinPlatform.current : platforms[0])
            var emittedPackage: LoomSkinPackage?
            var hasFailures = false
            for target in platforms {
                let package = try compile(url, official: !user, build: build, platform: target, formFactor: formFactor)
                if target == emitPlatform { emittedPackage = package }
                let failures = package.failures.keys.sorted()
                for key in failures { print("\(package.manifest.id) [\(target)]: skipped \(key): \(package.failures[key] ?? "")") }
                let summary = "\(package.chain.joined(separator: " > ")), platform \(target), build \(build), Loom \(Document.formatVersion), \(user ? "user" : "official") limits"
                print("\(package.manifest.id): \(failures.isEmpty ? "ok" : "\(failures.count) skipped") (\(summary))")
                if !failures.isEmpty { hasFailures = true }
            }
            if let emit {
                guard !user, url.pathExtension == "tgskin", let package = emittedPackage else { throw SkinError("--emit takes an official .tgskin") }
                try emitted(package, folder: url.deletingLastPathComponent(), build: build, platform: emitPlatform).write(to: URL(fileURLWithPath: emit), options: .atomic)
            }
            return hasFailures ? 1 : 0
        } catch {
            print("\(url.deletingPathExtension().lastPathComponent): refused: \(LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error)))")
            return 1
        }
    }

    static func emitted(_ package: LoomSkinPackage, folder: URL, build: Int, platform: String = LoomSkinPlatform.current) throws -> Data {
        let layers = try package.chain.map { id -> [String] in
            let bytes = try Data(contentsOf: folder.appendingPathComponent(id + ".tgskin"))
            return [id, sha256(bytes), "official"]
        }
        guard layers.last?.first == package.manifest.id else { throw SkinError("The compiled chain doesn't end with \(package.manifest.id)") }
        let header: [String: Any] = ["v": 1, "id": package.manifest.id, "platform": platform, "build": build, "loom": Int(Document.formatVersion),
                                     "prelude": sha256(Data(LoomPrelude.telegram.utf8)), "layers": layers]
        let json = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let length = json.count
        var payload = Data([UInt8((length >> 24) & 0xff), UInt8((length >> 16) & 0xff), UInt8((length >> 8) & 0xff), UInt8(length & 0xff)])
        payload.append(json)
        payload.append(try encoder.encode(package))
        return payload
    }

    static func sha256(_ data: Data) -> String {
        SHA256Digest.hexadecimal(SHA256Digest.hash(data))
    }

    private static func usage() -> Int32 {
        FileHandle.standardError.write(Data((checkUsage + "\n").utf8))
        return 2
    }

    static func appBuild(near url: URL) -> Int? {
        var candidates = [URL]()
        var folder = url.deletingLastPathComponent()
        while folder.path != "/" {
            candidates.append(folder)
            folder.deleteLastPathComponent()
        }
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        for folder in candidates {
            let plist = folder.appendingPathComponent("Telegram-Mac/Info.plist")
            guard let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            return (info["CFBundleVersion"] as? String).flatMap(Int.init)
        }
        return nil
    }

    static func layerBytes(_ url: URL) throws -> Data {
        let data: Data
        if LoomSkinFolder.isFolder(url) {
            data = try LoomSkinFolder.data(LoomSkinFolder.package(LoomSkinFolder.read(url, limit: LoomSkinFolder.maximumFolderBytes)))
        } else {
            data = try Data(contentsOf: url)
        }
        guard data.count <= LoomSkinPackage.maxInput else {
            throw SkinError("\(url.lastPathComponent) packs to \(data.count) bytes; the app opens skins up to \(LoomSkinPackage.maxInput) bytes")
        }
        return data
    }

    static func compile(_ url: URL, official: Bool, build: Int, platform: String = LoomSkinPlatform.current, formFactor: String? = nil) throws -> LoomSkinPackage {
        let folder = url.deletingLastPathComponent()
        var layers: [(bytes: Data, official: Bool)] = [(try layerBytes(url), official)]
        var named = Set<String>()
        while true {
            do {
                let input = try LoomSkinPackage.chain(layers)
                guard input.count <= LoomSkinPackage.maxChainInput else { throw SkinError("Skin too large or compiler unavailable") }
                return try LoomSkinPackage.compiled(try LoomCompileService.compiledSkin(input, build: build, platform: platform, formFactor: formFactor, checking: true), build: build, platform: platform)
            } catch {
                guard let parent = LoomSkinPackage.missingParent(error), layers.count < LoomSkinContracts.maximumChain, named.insert(parent).inserted else { throw error }
                let file = folder.appendingPathComponent(parent + ".tgskin")
                let source = FileManager.default.fileExists(atPath: file.path) ? file : folder.appendingPathComponent(parent, isDirectory: true)
                guard FileManager.default.fileExists(atPath: source.path) else { throw SkinError("Missing parent skin \(parent): no \(parent).tgskin or \(parent)/ in \(folder.path)") }
                layers.insert((try layerBytes(source), true), at: 0)
            }
        }
    }

    static func contracts(_ directory: String) throws {
        LoomHostProfile.current = .telegram
        let manager = FileManager.default
        let root = URL(fileURLWithPath: directory).appendingPathComponent("packages")
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let libraries = LoomHostProfile.telegram.libraries()
        var contracts = [String: LoomScreenContract]()
        for package in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let sources = package.appendingPathComponent("Sources")
            guard manager.fileExists(atPath: sources.path), package.lastPathComponent != "Loom" else { continue }
            for target in try manager.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) {
                let folder = target.appendingPathComponent("Loom")
                guard manager.fileExists(atPath: folder.path), let files = manager.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
                for case let file as URL in files where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") && !file.lastPathComponent.hasSuffix(".mock.loom") {
                    try autoreleasepool {
                        let compiled = try LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries)
                        guard let data = compiled.binary else { return }
                        let doc = try Document(data: data, limits: .bundled)
                        let id = file.deletingPathExtension().lastPathComponent
                        guard !LoomSkinPolicy.isProtected(id), doc.meta["sensitive"]?.isTruthy != true else { return }
                        contracts[id] = LoomScreenContract(doc)
                    }
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(contracts))
    }
}
