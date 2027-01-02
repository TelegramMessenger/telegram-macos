#if !APP_STORE
import Foundation
import AssistantStudio
import InputDataUI
import LoomCompilerXPC
import LoomApp; import LoomCore
@_spi(LoomTools) import LoomUI
import PlatformServices

struct SkinReview {
    let package: LoomSkinPackage
    let resolver: LoomScreenResolver
    var compiler = LoomCompilerClient.shared

    private static let hosts = Dictionary(LoomScreenCatalog.bundledScreens().map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })

    private func host(_ id: String) throws -> (Document, URL) {
        guard !TelegramSkins.locked(id), let url = Self.hosts[id] else {
            throw LoomOverrideError("Unknown or protected screen \(id). Choose an unlocked screen from loom_list_screens.")
        }
        var bundleURL = url
        for _ in 0..<4 { bundleURL.deleteLastPathComponent() }
        guard let bundle = Bundle(url: bundleURL) else { throw LoomOverrideError("Missing host bundle for \(id).") }
        let document = try LoomScreenSource.bundled(id: id, bundle: bundle).bundledDocument()
        guard document.meta["sensitive"]?.isTruthy != true else { throw LoomOverrideError("Remove sensitive target \(id).") }
        return (document, url)
    }

    func contract(_ id: String) throws -> [String: Any] {
        let value = try LoomScreenContract(host(id).0)
        return ["version": value.version, "states": value.states, "ids": value.ids, "handlers": value.handlers,
                "events": value.events, "passive": value.events.isEmpty]
    }

    func failures() -> [String: String] {
        var problems = package.failures
        for id in package.screens.keys where TelegramSkins.locked(id) || Self.hosts[id] != nil {
            problems[id] = "Choose a new unlocked id. Added screens cannot shadow Telegram screens."
        }
        for id in package.replacements.keys {
            do {
                let original = try LoomScreenContract(host(id).0)
                if !original.events.isEmpty {
                    problems[id] = "This screen requires host actions. Use loom_skin_override with BuiltIn() on a component instead."
                } else if let candidate = package.document(id, replacing: true), original.accepts(LoomScreenContract(candidate)) {
                    continue
                } else {
                    problems[id] = "Restore the state types, handler arities and ids from loom_skin_read with screen \(id), contract v\(original.version)."
                }
            } catch { problems[id] = String(describing: error) }
        }
        return problems
    }

    struct Sample {
        let id: String
        let document: Document
        let restricted: Bool
        let state: [String: Value]
    }

    func sample(_ id: String) throws -> Sample {
        if let document = package.document(id), !TelegramSkins.locked(id) {
            return Sample(id: id, document: document, restricted: true, state: [:])
        }
        let (base, url) = try host(id)
        let replacement = package.document(id, replacing: true)
        var document = replacement ?? base
        if replacement == nil, let prelude = package.prelude {
            guard let sourceURL = url.pathExtension == "loom" ? url : LoomScreenResolver.sources?.url(of: id) ?? resolver.baselineSource?(id),
                  let modules = resolver.baselineModules(for: id, bundledURL: sourceURL) else {
                throw LoomOverrideError("No signed source for \(id). Load the Telegram screen sources with loom_list_screens and retry.")
            }
            let source = try modules(sourceURL.lastPathComponent, nil)
            document = try compiler.compile(source.text, prelude: prelude, trust: .app,
                modules: modules, sourceID: source.id).document
            guard document.meta["sensitive"]?.isTruthy != true else { throw LoomOverrideError("Protected screen \(id).") }
        }
        let scenario = LoomDesignReview.scenario(beside: url)
        var state = scenario.map { LoomDesignReview.mockState(document, scenario: $0) } ?? [:]
        if id == "chatlist.list" {
            state["tokens"] = .record(LoomRecord((package.style?.tokens ?? [:]).mapValues(Value.int)))
        }
        if id == "settings.root" {
            let order = package.style?.settingsOrder.map { Value.list($0.map(Value.string)) } ?? .null
            state["data"] = ["modal": .bool(["modal", "layer"].contains(package.style?.presentations?["settings.root"]?.kind ?? "")), "ready": true, "g": 1, "rounded": true, "accounts": [], "language": "English",
                             "version": "Telegram", "skin": ["order": order],
                             "header": ["user": ["firstName": "Alex", "username": "alex"], "avatar": "avatar", "video": "", "markWidth": 0]]
        }
        return Sample(id: id, document: document, restricted: replacement != nil, state: state)
    }

    func render(_ samples: [Sample], images: [String: LoomPixelImage]) throws -> [String: Any] {
        guard let (context, themes) = TelegramSkins.snapshotContext?() else { throw LoomOverrideError("Missing offline themes.") }
        var results = [[String: String]](), changes = [String: [[String: Any]]]()
        var labels = [String]()
        var remaining = 4 << 20
        for sample in samples {
            for name in ["Day", "Night"] {
                try autoreleasepool {
                    guard let theme = themes.first(where: { $0.name == name })?.theme else { throw LoomOverrideError("Missing \(name) theme.") }
                    var offline = LoomUIContext(theme: theme, localize: context.localize)
                    offline = TelegramSkins.styled(offline, package: package, images: images, restricted: sample.restricted)
                    if sample.restricted { offline.maximumElements = 2048 }
                    else { offline.libraries = LoomDesignReview.offlineLibraries() }
                    let width = package.screens[sample.id] != nil ? 304 : 380
                    let frame = NSRect(x: 0, y: 0, width: width, height: 730)
                    var state = sample.state
                    if sample.restricted {
                        for binding in sample.document.sources where sample.document.functions[Int(binding.function)] == "skin.account" {
                            let key = sample.document.state[Int(binding.slot)].name
                            state[key] = ["name": "Alex Morgan", "initials": "AM", "username": "alex", "premium": false,
                                          "night": .bool(theme.isDark), "current": "1", "version": "13.5",
                                          "accounts": [["id": "1", "name": "Alex Morgan"], ["id": "2", "name": "Design Studio"]]]
                        }
                    }
                    let page = LoomApplicationPage(id: sample.id, document: sample.document, context: offline, initialState: state, frame: frame,
                                                   trust: sample.restricted ? .user : .app)
                    page.platformView?.updateNow()
                    guard let data = LoomPlatformView.withSoftwareSnapshot({ page.platformView?.snapshotPNG(scale: 2) }), data.count <= remaining else {
                        throw LoomOverrideError("Cannot capture \(sample.id) within 4 MiB. Request fewer screens.")
                    }
                    remaining -= data.count
                    let label = sample.id + " " + name
                    labels.append(label)
                    if let base = try? host(sample.id).0 {
                        let originalPage = LoomApplicationPage(id: sample.id, document: base, context: LoomUIContext(theme: theme, localize: context.localize), initialState: sample.state, frame: frame, trust: .app)
                        originalPage.platformView.updateNow()
                        changes[label] = LoomElementDiff.compare(originalPage.platformView.agentTree(limit: 5000, details: true, tokens: 64000), page.platformView.agentTree(limit: 5000, details: true, tokens: 64000), limit: 20)
                    }
                    results.append(["base64": data.base64EncodedString()])
                }
            }
        }
        return ["changesFromBuiltin": changes, "order": labels, "offline": true, "images": results]
    }
}
#endif
