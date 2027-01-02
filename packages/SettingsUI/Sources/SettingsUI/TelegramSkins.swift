import Foundation
import ColorPalette
import Colors
import FeatureNavigation
import InputDataUI
import LoomCompiler
import LoomTools
import LoomCompilerXPC
import LoomApp
import LoomDeveloperBridge
import LoomTelegram
import LoomUI
import LoomUpdates
import TelegramContext
import TelegramTheme
import ThemeSettings
import PlatformServices
import Strings

final class SkinProject {
    let id: String, name: String, files: [String: String]
    private let staging: URL, destination: URL
    var dirty = false
    var entry: String { files["manifest.json"] == nil ? "skin.json" : "manifest.json" }

    init(_ package: LoomSkinPackage, files: [String: String], folder: URL) throws {
        (id, name) = (package.manifest.id, package.manifest.name)
        self.files = files["manifest.json"] == nil ? files : files.merging(["style.json": "{}\n"]) { current, _ in current }
        destination = folder.appendingPathComponent(id + ".source")
        staging = folder.appendingPathComponent(UUID().uuidString)
        let directory = try DeveloperDirectory.privateFolder(staging)
        for (path, text) in self.files { try directory.write(path, bytes: Data(text.utf8)) }
    }

    deinit { try? FileManager.default.removeItem(at: staging) }

    func commit() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) { try Platform.current.regularFiles.replaceItem(at: destination, with: staging) }
        else { try manager.moveItem(at: staging, to: destination) }
        try? manager.removeItem(at: destination.deletingPathExtension().appendingPathExtension("tgskin"))
    }
}

public final class TelegramSkins {
    public static let shared = TelegramSkins()
    public static let isAvailable = true
    public static var navigate: ((any AccountContextProtocol, String) -> Void)?
    public static var hasNews: ((any AccountContextProtocol) -> Bool)?
    public static var verify: ((Data, Data) -> Bool)?
    public static var launchStamp: (() -> String)?
    public static var makesOwn = false

    let queue = DispatchQueue(label: "Telegram.Skins", qos: .userInitiated)
    private let lock = NSLock()
    private var untinted, current: RuntimeSkin?
    private var look: ThemePaletteSettings.Skin?
    var variants: [ColorPalette] { current?.variants ?? [] }
    private var usesColors = false
    public var persistTheme: ((String?, Bool?) -> Void)?
    private var themeID: String? { variants.isEmpty ? nil : selected?.manifest.id }
    private var singleVariantDark: Bool? { variants.count == 1 ? variants.first?.isDark : nil }

    static func variants(_ package: LoomSkinPackage) -> [ColorPalette] {
        guard let style = package.style else { return [] }
        return [dayClassicPalette, nightAccentPalette].compactMap { base in
            let native = base.isDark ? style.palette?.night : style.palette?.day
            let loom = base.isDark ? style.night : style.day
            guard native?.isEmpty == false || loom?.isEmpty == false else { return nil }
            let key = "palette." + package.manifest.id + (base.isDark ? ".night" : ".day")
            let accents = style.accents?[base.isDark ? "night" : "day"] ?? [native?["accent"] ?? loom?["accent"] ?? base.accent.hexString] + base.accentList.dropFirst().map(\.accent.hexString)
            return patched(base, colors: (native ?? [:]).merging(["basicAccent": accents[0]]) { $1 }, accents: accents).withUpdatedName(key)
        }
    }

    func accent(of colors: ColorPalette) -> PlatformColor {
        variants.contains { $0.name == colors.name } ? colors.basicAccent : colors.accent
    }

    func tinted(_ colors: ColorPalette, accent: PlatformColor) -> ColorPalette? {
        variants.contains { $0.name == colors.name } ? untinted?.tinted([colors.isDark ? "night" : "day": accent.hexString]).variants.first { $0.isDark == colors.isDark } : nil
    }

    public func syncTheme() {
        if selected != nil || selectedID == "builtin" { persistTheme?(themeID, singleVariantDark) }
    }

    public func resolve(_ stored: ThemePaletteSettings) -> (settings: ThemePaletteSettings, skinned: Bool) {
        let runtime = look == stored.skin ? current : untinted.map { $0.tinted(stored.skin?.id == $0.package.manifest.id ? stored.skin?.accents ?? [:] : [:]) }
        let result = Self.resolve(stored, for: runtime)
        if usesColors != result.skinned || look != result.settings.skin {
            (usesColors, look) = (result.skinned, result.settings.skin)
            lock.withLock { current = runtime }
            applyStyle()
        }
        return result
    }

    public static func resolve(_ stored: ThemePaletteSettings, for runtime: RuntimeSkin?) -> (settings: ThemePaletteSettings, skinned: Bool) {
        let package = runtime?.package, variants = runtime?.variants ?? []
        let id = variants.isEmpty ? nil : package?.manifest.id
        let settings = stored.skin?.id == id ? stored : stored.applyingSkin(id, dark: variants.count == 1 ? variants.first?.isDark : nil)
        let variant = settings.skin?.selected == true ? runtime?.tinted(settings.skin?.accents ?? [:]).variants.first { $0.isDark == settings.palette.isDark } : nil
        let paletted = variant.map { settings.withUpdatedPalette($0, selecting: false) } ?? settings
        let fontFamily = package?.style?.fontFamily.flatMap(ThemeFontFamily.init(rawValue:))
        let sized = package?.style?.tokens?["fontSize"].map { paletted.withUpdatedFontSize(CGFloat($0)) } ?? paletted
        return (fontFamily.flatMap { sized.fontFamily == .system ? sized.withUpdatedFontFamily($0) : nil } ?? sized, variant != nil)
    }

    private var resolver: LoomScreenResolver?
    var isInstalled: Bool { resolver != nil }
    private var dialogSubscriptions = [LoomOverrideWatcher.Subscription]()
    private var resetMonitor: PlatformObservation?
    var selected: LoomSkinPackage? { current?.package }
    var settings: Value {
        guard let selected else { return .null }
        return ["order": selected.style?.settingsOrder.map { .list($0.map(Value.string)) } ?? .null,
                "entry": LoomSkinHost.slots.contains("settings") ? .string(selected.manifest.name) : .null]
    }

    private var images = [String: LoomPixelImage]()
    weak var project: SkinProject?
    private var available = [LoomSkinManifest]()
    private var previews: [String: Value] = [:]
    private var catalogLoaded = false
    public typealias AppearanceReady = (Bool, @escaping () -> Bool, @escaping () -> Void) -> Void
    public var prepareAppearance: ((RuntimeSkin?, @escaping AppearanceReady) -> Void)?
    private var selection: Progress?
    private var busy = false
    private var refusal: (id: String, message: String)?
    #if !APP_STORE
    public static var snapshotContext: (() -> (LoomUIContext, [(name: String, theme: LoomTheme)]))?
    private var editing = false
    #endif
    var sequence = 0
    private var previewing: String?
    var compiler = LoomCompilerClient.shared
    var launched = false
    static let revalidationDelay: TimeInterval = 8, staleRevalidationDelay: TimeInterval = 1
    public static var restoresStaleLaunchPackage = isAvailable
    static let launchCacheVersion = 1
    private var observers: [UUID: (Value) -> Void] = [:]
    var build = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    private let domain = "Telegram.Skins." + (ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"] ?? "default")
    private let defaults = UserDefaults.settings
    private var imported: [String] { defaults.stringArray(forKey: domain + ".installed") ?? [] }
    var folder: URL? { resolver?.directory?.appendingPathComponent("Skins", isDirectory: true) }
    private var selectedID: String { defaults.string(forKey: domain + ".selected") ?? "builtin" }

    public func install(_ resolver: LoomScreenResolver) {
        guard Self.isAvailable else { return }
        self.resolver = resolver
        if let directory = resolver.directory {
            let watcher = LoomOverrideWatcher.shared(directory)
            dialogSubscriptions = ["alerts.modal", "input.text"].map { watcher.subscribe(id: $0) {} } + LoomSkinHost.installChrome(resolver, watcher)
        }
        if resetMonitor == nil {
            let keyDownMask: UInt64 = 1 << 10
            resetMonitor = Platform.current.input.monitorLocal(mask: keyDownMask) { [weak self] event in
                guard event.keyPress == KeyboardKey.R.rawValue, event.modifiers.intersection([.command, .option, .shift, .control]) == [.command, .option, .shift] else { return event }
                if !event.isARepeat { self?.load("builtin") }
                return nil
            }
        }
        LoomSkinHost.slot = { [weak self] slot, context in
            guard let package = self?.selected, let id = package.slots[slot] else { return }
            SkinDrawer.present(id, package: package, context: context)
        }
        LoomScreenResolver.activeSkin = { [weak self] in
            self.flatMap { skins in skins.lock.withLock { skins.current?.skin } }
        }
        if CommandLine.arguments.contains("-ResetSkin") { load("builtin") } else if selectedID != "builtin", launchURLs(selectedID).allSatisfy({ !FileManager.default.fileExists(atPath: $0.path) }),
                  Self.bundledURL(selectedID) == nil {
            beginLaunchCompile(selectedID)
        }
    }

    static let launchCompileBudget: TimeInterval = 1
    private var launchCompile: (id: String, deadline: DispatchTime, done: DispatchSemaphore)?
    private var launchCompiled: (package: LoomSkinPackage, layers: [LaunchLayer])?

    private func beginLaunchCompile(_ id: String) {
        guard launchCompile == nil, let folder else { return }
        let done = DispatchSemaphore(value: 0)
        launchCompile = (id, .now() + Self.launchCompileBudget, done)
        queue.async { [self] in
            let compiled = try? readLayers(id, folder: folder, remembering: true)
            lock.withLock { launchCompiled = compiled }
            done.signal()
            DispatchQueue.main.async { [weak self] in self?.launch() }
        }
    }

    private func awaitLaunchCompile(_ id: String) -> (package: LoomSkinPackage, layers: [LaunchLayer])? {
        if launchCompile == nil { beginLaunchCompile(id) }
        guard let pending = launchCompile, pending.id == id, pending.done.wait(timeout: pending.deadline) == .success else { return nil }
        pending.done.signal()
        return lock.withLock { launchCompiled.flatMap { $0.package.manifest.id == id ? $0 : nil } }
    }

    @discardableResult
    public func launch() -> Bool {
        guard Self.isAvailable, !launched, resolver != nil else { return false }
        launched = true
        guard sequence == 0, selectedID != "builtin" else { return false }
        let id = selectedID
        guard let restored = launchPackage(id) else { load(id); return false }
        record(restored.package.manifest, restored.package.preview)
        activate(restored.package, images: prepare(restored.package.assets))
        guard let folder else { return true }
        if let digest = restored.digest {
            let delay = restored.stale ? Self.staleRevalidationDelay : Self.revalidationDelay
            queue.asyncAfter(deadline: .now() + delay) { [weak self, generation = sequence] in
                self?.revalidate(id, digest: digest, stale: restored.stale, generation: generation, folder: folder)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.precompileDelay) { [weak self] in self?.precompileOthers() }
        return true
    }

    private func launchPackage(_ id: String) -> (package: LoomSkinPackage, digest: String?, stale: Bool)? {
        let cached = restoreLaunchPackage(id, allowingStale: true)
        if let cached, !cached.stale || Self.restoresStaleLaunchPackage { return (cached.package, cached.digest, cached.stale) }
        guard let compiled = bundledPackage(id) ?? awaitLaunchCompile(id) else { return cached.map { ($0.package, $0.digest, true) } }
        storeLaunchPackage(compiled.package, layers: compiled.layers)
        remember(compiled)
        return (compiled.package, nil, false)
    }

    static let bundledVersion = 1
    static let preludeDigest = LoomUpdateFormat.sha256(Data(LoomPrelude.telegram.utf8))

    static func bundledURL(_ id: String) -> URL? {
        guard LoomScreenResolver.isValidScreenId(id) else { return nil }
        return officialBundle.url(forResource: id, withExtension: "compiled", subdirectory: "OfficialSkins")
    }

    private func bundledPackage(_ id: String) -> (package: LoomSkinPackage, layers: [LaunchLayer])? {
        guard Self.isOfficial(id), let url = Self.bundledURL(id), let folder,
              let payload = try? Self.read(url, limit: LoomSkinPackage.maxReply + (1 << 20)) else { return nil }
        return Self.bundledPackage(payload, id: id, build: build) { try? Self.layerBytes($0, folder: folder) }
    }

    static func bundledPackage(_ payload: Data, id: String, build: Int, layer: (String) -> Data?) -> (package: LoomSkinPackage, layers: [LaunchLayer])? {
        guard let (header, body) = unpack(payload), header["v"] as? Int == bundledVersion, header["id"] as? String == id,
              header["build"] as? Int == build, header["loom"] as? Int == Int(Document.formatVersion), header["prelude"] as? String == preludeDigest,
              let listed = header["layers"] as? [[String]], !listed.isEmpty, listed.last?.first == id else { return nil }
        var layers: [LaunchLayer] = []
        for fields in listed {
            guard fields.count == 3, fields[2] == "official", LoomScreenResolver.isValidScreenId(fields[0]),
                  let bytes = layer(fields[0]), LoomUpdateFormat.sha256(bytes) == fields[1] else { return nil }
            layers.append(LaunchLayer(id: fields[0], digest: fields[1], official: true))
        }
        guard let package = (try? PropertyListDecoder().decode(LoomSkinPackage.self, from: body))?.sharingPreludes, package.manifest.id == id,
              (try? package.validate(build: build)) != nil else { return nil }
        return (package, layers)
    }

    static func unpack(_ payload: Data) -> (header: [String: Any], body: Data)? {
        guard payload.count > 4 else { return nil }
        let prefix = Array(payload.prefix(4))
        let length = Int(prefix[0]) << 24 | Int(prefix[1]) << 16 | Int(prefix[2]) << 8 | Int(prefix[3])
        let start = payload.startIndex + 4
        guard length <= payload.count - 4,
              let header = try? JSONSerialization.jsonObject(with: payload.subdata(in: start..<(start + length))) as? [String: Any] else { return nil }
        return (header, payload.subdata(in: (start + length)..<payload.endIndex))
    }

    static let precompileDelay: TimeInterval = 20
    private var precompiling = false

    private func precompileOthers() {
        guard Self.isAvailable, let folder else { return }
        let ids = (Self.officialIDs + imported.prefix(16)).filter { $0 != selectedID }
        guard !ids.isEmpty, !precompiling else { return }
        precompiling = true
        DispatchQueue.global(qos: .utility).async { [self] in
            precompile(ids, folder: folder)
            DispatchQueue.main.async { self.precompiling = false }
        }
    }

    private func precompile(_ ids: [String], folder: URL) {
        removeLaunchPackages(keeping: Set(ids + [selectedID]))
        var kept = false
        for id in ids {
            autoreleasepool {
                let package: LoomSkinPackage
                if let cached = restoreLaunchPackage(id, remembering: !kept), !cached.stale { package = cached.package } else {
                    guard let made = try? readLayers(id, folder: folder, remembering: !kept), !made.package.manifest.abstract else { return }
                    package = made.package
                    storeLaunchPackage(package, layers: made.layers)
                }
                kept = true
                guard let userPrelude = resolver?.userPrelude else { return }
                let skin = Self.runtime(package, source: folder.appendingPathComponent(id + ".tgskin")).skin
                guard !userPrelude.isPrepared(skin) else { return }
                let done = DispatchSemaphore(value: 0)
                userPrelude.prepare(skin, within: 120, priority: .utility) { done.signal() }
                done.wait()
            }
        }
    }

    #if DEBUG
    private var checkoutMonitor: PlatformObservation?
    private var checkoutRevision = 0
    private var checkoutBytes: Data?
    private var checkoutStart = Date()

    public func observeCheckout(_ directory: URL) {
        checkoutMonitor?.cancel()
        checkoutMonitor = Platform.current.regularFiles.observeDirectory(directory.path, queue: .main) { [weak self] _ in self?.previewCheckout(directory) }
    }

    private func previewCheckout(_ directory: URL) {
        guard let id = selected?.manifest.id, id == selectedID, Self.isOfficial(id), !busy,
              let folder, let resolver else { return }
        checkoutRevision += 1
        let revision = checkoutRevision, generation = sequence
        let url = directory.appendingPathComponent(id + ".tgskin")
        let previous = checkoutBytes, start = checkoutStart
        queue.async { [self] in
            do {
                guard let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified >= start else { return }
                let data = try Self.read(url)
                guard data != previous else { return }
                let package = try compileLayers(data, official: true, folder: folder).package
                guard package.manifest.id == id, package.failures.isEmpty else { throw LoomOverrideError("Invalid checkout skin") }
                #if !APP_STORE
                let problems = SkinReview(package: package, resolver: resolver).failures()
                guard problems.isEmpty else { throw LoomOverrideError("Invalid checkout skin: \(problems.keys.sorted())") }
                #endif
                let images = prepare(package.assets)
                DispatchQueue.main.async { [self] in
                    guard generation == sequence, revision == checkoutRevision, !busy, selected?.manifest.id == id else { return }
                    sequence += 1
                    activate(package, images: images, preview: url)
                    checkoutBytes = data
                    notify()
                }
            } catch {
                NSLog("Loom skin preview %@ failed: %@", id, String(describing: error))
            }
        }
    }
    #endif

    static func locked(_ id: String) -> Bool { LoomSkinPolicy.isProtected(id) || LoomScreenResolver.lockedScreen?(id) == true }

    private func notify() {
        let value: Value = ["featured": .list(variants.map { ["id": .string($0.name), "dark": .bool($0.isDark)] }), "selected": .string(selected?.manifest.id ?? "builtin"), "busy": .bool(busy), "switching": selection == nil ? .null : .int(sequence),
                            "refused": refusal.map { ["id": .string($0.id), "message": .string($0.message)] } ?? .null,
                            "skipped": .int(selected?.failures.count ?? 0),
                            "items": .list(available.map { info in
                                ["id": .string(info.id), "name": .string(info.name), "official": .bool(Self.isOfficial(info.id)), "author": .string(info.author), "version": .int(info.version),
                                 "preview": previews[info.id] ?? .null]
                            })]
        for emit in Array(observers.values) { emit(value) }
    }

    public struct RuntimeSkin {
        public let package: LoomSkinPackage
        public let skin: LoomScreenResolver.Skin
        let variants: [ColorPalette]
        let implemented: Set<String>
        let icons: LoomIconSet?
        let themes: (day: LoomThemeStyle, night: LoomThemeStyle)
        var accents: [String: String] = [:]

        func tinted(_ accents: [String: String]) -> RuntimeSkin {
            let bases = variants.filter { accents[$0.isDark ? "night" : "day"] != nil }.map { palette -> (String, Value) in
                let colors = Dictionary(uniqueKeysWithValues: PaletteColor.allCases.map { ($0.stringValue, Value.string(palette[$0].loomSRGBHex)) })
                return (palette.isDark ? "night" : "day", ["own": .string(palette.basicAccent.hexString), "colors": .record(LoomRecord(colors))])
            }
            guard accents != self.accents, let source = (try? JSONEncoder().encode(package.style)).flatMap({ LoomJSON.decodeUTF8($0, maxBytes: LoomSkinPackage.maxInput, maxNodes: 32768) }),
                  let changed = LoomJSON.boundedObject(SettingsLogicDocument("settings.skin_tint").run("tint", [source, .record(LoomRecord(accents.mapValues(Value.string))), .record(LoomRecord(Dictionary(uniqueKeysWithValues: bases)))], result: "style")) as? [String: Any],
                  let style = try? JSONDecoder().decode(LoomSkinStyle.self, from: JSONSerialization.data(withJSONObject: changed)) else { return self }
            var package = package
            package.style = style
            return RuntimeSkin(package: package, skin: skin, variants: variants.map { TelegramSkins.patched($0, colors: ($0.isDark ? style.palette?.night : style.palette?.day) ?? [:]) },
                               implemented: implemented, icons: icons, themes: TelegramSkins.themeStyles(package), accents: accents)
        }
    }

    public static func runtime(_ compiled: LoomSkinPackage, source: URL) -> RuntimeSkin {
        let package = compiled.withoutCompileInputs
        let prelude = compiled.prelude.map(LoomPreludeText.init)
        let protectedPrelude = compiled.protectedPrelude.flatMap { $0 == compiled.prelude ? prelude : LoomPreludeText($0) }
        let replacements = package.replacements.compactMapValues { LoomPageRules.violation($0, set: "skinReplacement") == nil ? try? Document(data: $0) : nil }
        let skin = LoomScreenResolver.Skin(preludeText: prelude, protectedPreludeText: protectedPrelude, source: source,
                                           isLocked: { LoomScreenResolver.lockedScreen?($0) == true }, isProtected: LoomSkinPolicy.isProtected,
                                           replacement: { replacements[$0] }, failed: { package.failures[$0] != nil },
                                           official: prelude != nil && protectedPrelude === prelude)
        return RuntimeSkin(package: package, skin: skin, variants: variants(package), implemented: compiled.implementations.map { Set($0.keys) } ?? [], icons: package.iconSet(), themes: themeStyles(package))
    }

    private func prepareSwitch(_ runtime: RuntimeSkin?, ticket: Progress, apply: @escaping (Bool, (() -> Void)?) -> Void) {
        func ready(_ colors: Bool, _ current: @escaping () -> Bool, _ show: @escaping () -> Void) {
            guard !ticket.isCancelled else { return }
            func finish(_ success: Bool) {
                guard !ticket.isCancelled else { return }
                guard success else { return apply(false, nil) }
                guard current() else { return prepareSwitch(runtime, ticket: ticket, apply: apply) }
                LoomAppearance.change { apply(colors, show) }
            }
            guard let runtime, let prelude = resolver?.userPrelude else { return finish(true) }
            prelude.prepareSwitch(runtime.skin, cancelled: { ticket.isCancelled }, completion: finish)
        }
        if let prepareAppearance { prepareAppearance(runtime, ready) } else { ready(runtime?.variants.isEmpty == false, { true }, {}) }
    }

    private func activate(_ compiled: LoomSkinPackage?, images: [String: LoomPixelImage] = [:], preview: URL? = nil, runtime prepared: RuntimeSkin? = nil, show: (() -> Void)? = nil) {
        guard let resolver, let folder else { return }
        self.images = images
        #if DEBUG
        checkoutBytes = nil
        checkoutStart = Date()
        #endif
        let id = compiled?.manifest.id ?? "builtin"
        let made = prepared ?? compiled.map { Self.runtime($0, source: preview ?? folder.appendingPathComponent(id + ".tgskin")) }
        let package = made?.package
        if preview == nil { defaults.set(id, forKey: domain + ".selected") }
        if package == nil, let launchURL { Self.removeCache(launchURL) }
        untinted = made
        lock.withLock { current = made?.tinted(look?.id == id ? look?.accents ?? [:] : [:]) }
        LoomSkinHost.presentations = (package?.style?.presentations ?? [:]).mapValues(\.record)
        LoomSkinHost.motionDuration = package?.style?.motion?.duration
        LoomSkinHost.modalCornerRadius = package?.style?.tokens?["modalCornerRadius"]
        LoomSkinHost.tokens = package?.style?.tokens ?? [:]
        LoomSkinHost.stylesProtected = made?.skin.protectedPreludeText != nil
        LoomSkinHost.official = package.map { $0.chain.allSatisfy(Self.isOfficial) } ?? false
        LoomSkinHost.implemented = made?.implemented ?? []
        ThemeIconRoles.apply(package?.theme?.icons ?? [:], icons: made?.icons)
        LoomSkinHost.split = package?.style.map { style in
            var fields = LoomRecord()
            if style.tabBar == "hidden" { fields["navigationTabHeight"] = .int(0) }
            if let side = style.sidebar { fields["layout"] = .string(side) }
            if let side = style.folders { fields["foldersSide"] = .string(side) }
            if let width = style.foldersWidth { fields["foldersWidth"] = .int(width) }
            if let width = style.sidebarWidth { fields["sidebarWidth"] = .int(width) }
            return fields
        }
        LoomSkinHost.slots = Set(package?.slots.compactMap { package?.screens[$0.value] == nil ? nil : $0.key } ?? [])
        applyStyle()
        LoomSkinHost.refresh(resolver, show: show)
        if preview == nil { syncTheme() }
    }

    private func applyStyle() {
        let package = selected
        LoomSkinHost.titlebar = nil
        if let style = package?.style, let bar = style.titlebar, bar.style == "filled" {
            let key = bar.color ?? "card"
            LoomSkinHost.titlebar = (bar.text ?? "Telegram", usesColors ? style.day?[key].flatMap(LoomSkinMenuStyle.color) : nil,
                                     usesColors ? style.night?[key].flatMap(LoomSkinMenuStyle.color) : nil, bar.unread == true)
        }
        Self.applyChrome(package?.style, colors: usesColors)
        let images = self.images
        LoomSkinHost.style = package.map { package in
            let themes = usesColors ? current?.themes ?? Self.themeStyles(package) : Self.themeStyles(package, colors: false)
            return { id, context, origin in
                if LoomSkinHost.keepsBuiltInLook(id) { return LoomSkinHost.unskinned?(context) ?? context }
                guard package.failures[id] == nil, package.replacements[id] == nil || origin == .skin else { return context }
                return Self.styled(context, package: package, images: images, restricted: origin == .skin, themes: themes)
            }
        }
    }

    public static func applyChrome(_ style: LoomSkinStyle?, colors: Bool = true) {
        LoomSkinHost.chat = style.map { LoomChatStyle(tokens: $0.tokens ?? [:], bubbles: $0.bubbles, header: $0.chatHeader?.layout, headerAvatar: $0.chatHeader?.avatar, panels: $0.chatHeader?.panels, composer: $0.composer?.layout, composerPanels: $0.composer?.panels, titleActionWidth: $0.chatListButtons == "title" ? 38 : 0) }
        LoomSkinHost.windowMaterial = style?.glass
        MessageBubbleStyle.apply(style.map { MessageBubbleStyle(tokens: $0.tokens ?? [:], tail: $0.bubbleTail) } ?? .standard)
        LoomSkinHost.menu = style?.menu.map { LoomSkinMenuStyle(radius: $0.radius, padding: $0.padding, itemHeight: $0.itemHeight, day: colors ? $0.day ?? [:] : [:], night: colors ? $0.night ?? [:] : [:], stage: colors ? $0.stage ?? [:] : [:]) }
        LoomSkinHost.toast = LoomRecord(["fadeIn": style?.toast?.fadeIn, "fadeOut": style?.toast?.fadeOut, "duration": style?.toast?.duration].compactMapValues { $0.map(Value.int) })
        let motion = style?.motion
        LoomSkinHost.applyMotion(curve: motion?.curve, layer: motion?.layer, section: motion?.section, sectionShift: motion?.sectionShift, header: motion?.header, menuShow: motion?.menuShow, menuHide: motion?.menuHide)
        LoomScrollIndicator.style = style?.scrollbar.map { bar in
            let width = bar.width ?? 4
            return LoomScrollIndicator.Style(width: CGFloat(width), radius: CGFloat(bar.radius ?? width / 2), inset: CGFloat(bar.inset ?? 2),
                                             day: colors ? bar.day.flatMap(LoomSkinMenuStyle.color) : nil, night: colors ? bar.night.flatMap(LoomSkinMenuStyle.color) : nil,
                                             top: bar.top.map { CGFloat($0) }, bottom: bar.bottom.map { CGFloat($0) }, hoverWidth: bar.hoverWidth.map { CGFloat($0) },
                                             hold: bar.hold.map { TimeInterval($0) / 1000 }, fade: bar.fade.map { TimeInterval($0) / 1000 })
        }
        LoomSkinHost.wallpaper = (colors ? style?.wallpaper : nil).map { wallpapers in
            func make(_ wallpaper: LoomSkinStyle.Wallpaper?) -> LoomSkinWallpaper? {
                wallpaper.map { LoomSkinWallpaper(colors: $0.colors, rotation: $0.rotation ?? 0, pattern: $0.pattern ?? false, intensity: $0.intensity ?? 50) }
            }
            return (make(wallpapers.day), make(wallpapers.night))
        }
    }

    public static func patched(_ base: ColorPalette, colors: [String: String], accents: [String]? = nil) -> ColorPalette {
        PaletteFile.patched(base, hexColors: colors.filter { LoomSkinPackage.paletteKeys.contains($0.key) && LoomSkinPackage.isPaletteColor($0.value) },
                            accentList: accents?.compactMap { PlatformColor(hexString: $0).map { PaletteAccentColor($0) } })
    }

    static func image(width: Int, height: Int, rgba: Data) -> LoomPixelImage? {
        let row = width.multipliedReportingOverflow(by: 4), count = row.partialValue.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !row.overflow, !count.overflow, count.partialValue == rgba.count, let space = LoomColorSpace(name: LoomColorSpace.sRGB) else { return nil }
        return LoomBitmap.image(premultiplied(rgba), width: width, height: height, bytesPerRow: row.partialValue, space: space)
    }

    static func premultiplied(_ rgba: Data) -> [UInt8] {
        var pixels = [UInt8](rgba)
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[pixel + 3])
            for channel in pixel ..< pixel + 3 { pixels[channel] = UInt8((Int(pixels[channel]) * alpha + 127) / 255) }
            pixels.swapAt(pixel, pixel + 2)
        }
        return pixels
    }

    private func prepare(_ assets: [String: LoomSkinAsset]) -> [String: LoomPixelImage] {
        Dictionary(uniqueKeysWithValues: assets.compactMap { id, asset in Self.image(width: asset.width, height: asset.height, rgba: asset.rgba).map { ("asset." + id, $0) } })
    }

    func drawerContext(_ base: LoomUIContext, package: LoomSkinPackage) -> LoomUIContext {
        Self.styled(base, package: package, images: images, restricted: true, themes: Self.themeStyles(package, colors: usesColors))
    }

    public static func themeStyles(_ package: LoomSkinPackage, colors: Bool = true) -> (day: LoomThemeStyle, night: LoomThemeStyle) {
        var fonts = [String: CGFloat]()
        for (token, font) in [("fontSize", "body"), ("rowFontSize", "row")] {
            if let size = package.style?.tokens?[token] { fonts[font] = CGFloat(size) }
        }
        func style(_ palette: [String: String]?) -> LoomThemeStyle {
            var colors = (palette ?? [:]).compactMapValues(LoomSkinMenuStyle.color)
            LoomSkinThemeKeys.cascade(&colors)
            return LoomThemeStyle(colors: colors, fontSizes: fonts)
        }
        return (style(colors ? package.style?.day : nil), style(colors ? package.style?.night : nil))
    }

    public static func styled(_ base: LoomUIContext, package: LoomSkinPackage, images: [String: LoomPixelImage], restricted: Bool = false, themes: (day: LoomThemeStyle, night: LoomThemeStyle)? = nil) -> LoomUIContext {
        var context = base
        let lookup = base.theme.images
        if !images.isEmpty || restricted {
            context.theme.images = { name in
                if name.hasPrefix("asset.") { return images[name] }
                if restricted, !name.hasPrefix("symbol:") { return nil }
                return lookup?(name)
            }
        }
        if restricted { context.theme.prefetchImages = nil }
        let style = package.style
        let themes = themes ?? themeStyles(package)
        (base.theme.isDark ? themes.night : themes.day).apply(to: &context.theme)
        if style?.glass == "flat" || style?.glass == "classic" { Hosts.current.removeSystemGlass(from: &context) }
        return context
    }

    private static func read(_ url: URL, limit: Int = LoomSkinPackage.maxInput) throws -> Data {
        guard let file = Platform.current.regularFiles.readFile(url, maximumBytes: limit) else { throw LoomOverrideError("Invalid skin file") }
        return Data(file.bytes)
    }

    static var officialBundle = Bundle.main

    struct LaunchLayer {
        let id: String, digest: String
        let official: Bool
    }

    func compileLayers(_ data: Data, official: Bool, folder: URL) throws -> (package: LoomSkinPackage, layers: [LaunchLayer]) {
        var layers: [(bytes: Data, official: Bool)] = [(data, official)]
        var names = [""]
        var named = Set<String>()
        while true {
            do {
                let package = try compiler.compileSkin(try LoomSkinPackage.chain(layers), build: build)
                names[names.count - 1] = package.manifest.id
                let launch = zip(names, layers).map { LaunchLayer(id: $0, digest: LoomUpdateFormat.sha256($1.bytes), official: $1.official) }
                return (package, launch)
            } catch {
                guard let parent = LoomSkinPackage.missingParent(error), layers.count < LoomSkinContracts.maximumChain, named.insert(parent).inserted else { throw error }
                layers.insert((try packageBytes(parent, folder: folder), Self.isOfficial(parent)), at: 0)
                names.insert(parent, at: 0)
            }
        }
    }

    var launchFolder: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first, let directory = resolver?.directory else { return nil }
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("Loom Skins", isDirectory: true)
            .appendingPathComponent(directory.lastPathComponent, isDirectory: true)
    }

    private var launchURL: URL? { launchFolder?.appendingPathComponent(domain + ".launch") }

    private func launchURL(_ id: String) -> URL? {
        guard LoomScreenResolver.isValidScreenId(id) else { return nil }
        return launchFolder?.appendingPathComponent(domain + "." + id + ".launch")
    }

    private func launchURLs(_ id: String) -> [URL] { [launchURL(id), launchURL].compactMap { $0 } }


    static func digest(_ package: LoomSkinPackage) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(package)).map(LoomUpdateFormat.sha256)
    }

    private func launchHeader(_ id: String) -> [String: Any]? {
        Self.launchStamp.map { ["v": Self.launchCacheVersion, "id": id, "stamp": $0(), "build": build, "loom": Int(Document.formatVersion)] }
    }

    private func storeLaunchPackage(_ package: LoomSkinPackage, layers: [LaunchLayer], digest known: String? = nil) {
        let id = package.manifest.id
        guard let url = launchURL(id), let signer = resolver?.signer, var header = launchHeader(id) else { return }
        let legacy = launchURL
        queue.async {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            guard let digest = known ?? Self.digest(package), let body = try? encoder.encode(package) else { return }
            header["layers"] = layers.map { [$0.id, $0.digest, $0.official ? "official" : "imported"] }
            header["digest"] = digest
            guard let json = try? JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]) else { return }
            let length = json.count
            var payload = Data([UInt8((length >> 24) & 0xff), UInt8((length >> 16) & 0xff), UInt8((length >> 8) & 0xff), UInt8(length & 0xff)])
            payload.append(json)
            payload.append(body)
            guard let signature = signer.signature(fileName: url.lastPathComponent, data: payload) else { return }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try payload.write(to: url, options: .atomic)
                try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(url), options: .atomic)
                if let legacy, url != legacy { Self.removeCache(legacy) }
            } catch {
                NSLog("Loom skin launch cache for %@ was not written: %@", id, String(describing: error))
            }
        }
    }

    private func removeLaunchPackages(keeping ids: Set<String>) {
        guard let launchFolder, let files = try? FileManager.default.contentsOfDirectory(atPath: launchFolder.path) else { return }
        let kept = Set(ids.compactMap { launchURL($0)?.lastPathComponent })
        let prefix = domain + "."
        for name in files where name.hasPrefix(prefix) && name.hasSuffix(".launch") && name != prefix + "launch" && !kept.contains(name) {
            Self.removeCache(launchFolder.appendingPathComponent(name))
        }
    }

    private static func removeCache(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(url))
    }

    private func restoreLaunchPackage(_ id: String, remembering: Bool = true, allowingStale: Bool = TelegramSkins.restoresStaleLaunchPackage) -> (package: LoomSkinPackage, digest: String, stale: Bool)? {
        guard let url = launchURLs(id).first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let folder, let signer = resolver?.signer,
              let payload = try? Self.read(url, limit: LoomSkinPackage.maxReply + (1 << 20)),
              let sidecar = try? Self.read(LoomScreenResolver.signatureURL(url), limit: 256),
              signer.verify(fileName: url.lastPathComponent, data: payload, sidecar: sidecar) == .signed,
              let (header, body) = Self.unpack(payload) else { return nil }
        guard let expected = launchHeader(id), header["v"] as? Int == expected["v"] as? Int, header["id"] as? String == id,
              header["loom"] as? Int == expected["loom"] as? Int,
              let digest = header["digest"] as? String, let layers = header["layers"] as? [[String]], !layers.isEmpty, layers.last?.first == id else { return nil }
        var stale = header["build"] as? Int != build || header["stamp"] as? String != expected["stamp"] as? String
        for layer in layers {
            guard layer.count == 3, LoomScreenResolver.isValidScreenId(layer[0]), (layer[2] == "official") == Self.isOfficial(layer[0]),
                  let bytes = try? Self.layerBytes(layer[0], folder: folder) else { return nil }
            if LoomUpdateFormat.sha256(bytes) != layer[1] { stale = true }
        }
        guard !stale || allowingStale else { return nil }
        guard let package = (try? PropertyListDecoder().decode(LoomSkinPackage.self, from: body))?.sharingPreludes,
              package.manifest.id == id, (try? package.validate(build: build)) != nil else { return nil }
        if !stale, remembering { remember((package, layers.map { LaunchLayer(id: $0[0], digest: $0[1], official: $0[2] == "official") })) }
        return (package, digest, stale)
    }

    private static func layerBytes(_ id: String, folder: URL) throws -> Data {
        if let downloaded = downloadedOfficial(id) { return downloaded }
        if let url = officialBundle.url(forResource: id, withExtension: "tgskin", subdirectory: "OfficialSkins") { return try read(url) }
        return try read(folder.appendingPathComponent(id + ".tgskin"))
    }

    func revalidate(_ id: String, digest: String, stale: Bool, generation: Int, folder: URL) {
        guard let (package, layers) = try? readLayers(id, folder: folder, remembering: true),
              let fresh = Self.digest(package), stale || fresh != digest else { return }
        DispatchQueue.main.async { [self] in
            guard generation == sequence, selected?.manifest.id == id, !busy else { return }
            if fresh == digest { storeLaunchPackage(package, layers: layers, digest: fresh) }
            else { load(id) }
        }
    }

    private func packageBytes(_ id: String, folder: URL) throws -> Data {
        guard LoomScreenResolver.isValidScreenId(id) else { throw LoomOverrideError("Invalid skin id") }
        if let downloaded = Self.downloadedOfficial(id) { return downloaded }
        if Self.isOfficial(id) {
            guard let url = Self.officialBundle.url(forResource: id, withExtension: "tgskin", subdirectory: "OfficialSkins") else { throw LoomOverrideError("Missing skin") }
            let data = try Self.read(url)
            if let signature = Self.officialBundle.url(forResource: id + ".tgskin", withExtension: "sig", subdirectory: "OfficialSkins") {
                guard Self.verify?(data, try Self.read(signature, limit: 64)) == true else { throw LoomOverrideError("Invalid official skin signature") }
            } else if Bundle.main.object(forInfoDictionaryKey: "TGLoomABI") != nil {
                throw LoomOverrideError("Missing official skin signature")
            }
            return data
        }
        if let directory = try? DeveloperDirectory(folder.appendingPathComponent(id + ".source")) {
            var files = [String: String](), remaining = LoomSkinPackage.maxInput
            for path in try directory.files(allowed: { _ in true }, descend: { ["components", "icons", "replacements"].contains($0) }, limit: LoomSkinFolder.maximumFiles) {
                let bytes = try directory.read(path, limit: remaining)
                remaining -= bytes.count
                guard let text = String(data: bytes, encoding: .utf8) else { throw LoomOverrideError("Invalid skin source") }
                files[path] = text
            }
            return try compiler.packSkinFolder(files)
        }
        return try Self.read(folder.appendingPathComponent(id + ".tgskin"))
    }

    private func listing(_ id: String, folder: URL) -> (manifest: LoomSkinManifest, preview: Value)? {
        var layers = [(manifest: LoomSkinManifest, style: [String: Any])](), next: String? = id
        while let key = next {
            guard layers.count < LoomSkinContracts.maximumChain, Self.isOfficial(key), let bytes = try? packageBytes(key, folder: folder),
                  let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any], let fields = object["manifest"] as? [String: Any],
                  let manifest = try? JSONDecoder().decode(LoomSkinManifest.self, from: JSONSerialization.data(withJSONObject: fields)) else { return nil }
            layers.append((manifest, object["style"] as? [String: Any] ?? [:]))
            next = manifest.extends
        }
        let merged = layers.reversed().reduce([:]) { LoomSkinCascade.merge($0, $1.style) }
        guard let style = try? JSONDecoder().decode(LoomSkinStyle.self, from: JSONSerialization.data(withJSONObject: merged)) else { return nil }
        return (layers[0].manifest, LoomSkinPackage.preview(style))
    }

    private func readLayers(_ id: String, folder: URL, remembering: Bool = false) throws -> (package: LoomSkinPackage, layers: [LaunchLayer]) {
        if let known = recentlyCompiled(id, folder: folder) { return known }
        if remembering, let restored = restoreLaunchPackage(id), !restored.stale, let known = recentlyCompiled(id, folder: folder) { return known }
        let compiled = try bundledPackage(id) ?? compileLayers(packageBytes(id, folder: folder), official: Self.isOfficial(id), folder: folder)
        guard compiled.package.manifest.id == id else { throw LoomOverrideError("Skin id changed") }
        if remembering { remember(compiled) }
        return compiled
    }

    public var previewSkins: [String: () throws -> LoomPreviewSkin] {
        guard let folder else { return [:] }
        return Dictionary(uniqueKeysWithValues: Set(Self.officialIDs + imported).map { id in
            (id, { [self] in
                let value = try readLayers(id, folder: folder).package
                let art = prepare(value.assets)
                return LoomPreviewSkin(prelude: value.prelude ?? LoomPrelude.telegram) { Self.styled($0, package: value, images: art, restricted: true) }
            })
        })
    }

    static var recentCount = 2
    private var recent = [(package: LoomSkinPackage, layers: [LaunchLayer])]()

    private func remember(_ compiled: (package: LoomSkinPackage, layers: [LaunchLayer])) {
        lock.withLock { recent = Array(([compiled] + recent.filter { $0.package.manifest.id != compiled.package.manifest.id }).prefix(Self.recentCount)) }
    }

    private func recentlyCompiled(_ id: String, folder: URL) -> (package: LoomSkinPackage, layers: [LaunchLayer])? {
        guard let known = lock.withLock({ recent.first { $0.package.manifest.id == id } }) else { return nil }
        return known.layers.allSatisfy { layer in
            layer.official == Self.isOfficial(layer.id) && (try? packageBytes(layer.id, folder: folder)).map(LoomUpdateFormat.sha256) == layer.digest
        } ? known : nil
    }

    private func record(_ manifest: LoomSkinManifest, _ preview: Value) {
        if let index = available.firstIndex(where: { $0.id == manifest.id }) { available[index] = manifest }
        else { available.append(manifest) }
        previews[manifest.id] = preview
    }

    func load(_ id: String?, url: URL? = nil, action: String = "", name: String = "", files: [String: String]? = nil,
              context: (any AccountContextProtocol)? = nil, completion: ((String?) -> Void)? = nil) {
        guard let folder else { return }
        sequence += 1
        let generation = sequence, installed = imported, wanted = selectedID, active = selected?.manifest.id, editing = project
        refusal = nil
        selection?.cancel()
        let ticket = Progress(totalUnitCount: 1)
        selection = id != nil && action.isEmpty ? ticket : nil
        busy = true
        notify()
        func finish(_ error: Error? = nil) {
            guard generation == sequence else { completion?("Selection changed"); return }
            selection = nil
            busy = false
            if let error { refusal = Self.refused(id ?? url?.deletingPathExtension().lastPathComponent ?? "", error) }
            completion?(refusal?.message)
            notify()
            if !catalogLoaded, !observers.isEmpty { load(nil) }
        }
        func switchTo(_ runtime: RuntimeSkin?, images: [String: LoomPixelImage] = [:], cache: @escaping () -> Void = {}) {
            prepareSwitch(runtime, ticket: ticket) { [self] colors, show in
                guard generation == sequence else { return }
                guard let show else { return finish(LoomOverrideError("Skin screen preparation failed")) }
                previewing = nil
                usesColors = colors
                if let package = runtime?.package { record(package.manifest, package.preview) }
                activate(runtime?.package, images: images, runtime: runtime) {
                    show()
                    finish()
                }
                cache()
            }
        }
        if id == "builtin" && action.isEmpty { return switchTo(nil) }
        queue.async { [self] in
            guard !ticket.isCancelled else { return }
            do {
                if id == nil && url == nil {
                    var catalog = [LoomSkinManifest](), looks: [String: Value] = [:]
                    var refused: (id: String, message: String)?
                    for key in Self.officialIDs + installed.prefix(16) {
                        do {
                            let listed = key != wanted || key == active ? listing(key, folder: folder) : nil
                            let compiled = listed == nil ? try readLayers(key, folder: folder).package : nil
                            guard let (manifest, preview) = listed ?? compiled.map({ (manifest: $0.manifest, preview: $0.preview) }), !manifest.abstract else { continue }
                            catalog.append(manifest)
                            looks[key] = preview
                        } catch { if key == wanted { refused = Self.refused(key, error) } }
                    }
                    return DispatchQueue.main.async { [self] in
                        guard generation == sequence else { return }
                        (available, previews, refusal, catalogLoaded) = (catalog, looks, refused, true)
                        finish()
                    }
                }
                let package: LoomSkinPackage, layers: [LaunchLayer]
                var staged: SkinProject?
                if action == "import", let url {
                    #if canImport(Darwin)
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    #endif
                    let bytes = url.hasDirectoryPath || LoomSkinFolder.isFolder(url) ? try compiler.packSkinFolder(LoomSkinFolder.read(url)) : try Self.read(url)
                    (package, layers) = try compileLayers(bytes, official: false, folder: folder)
                    let key = package.manifest.id
                    guard !Self.isOfficial(key), installed.count < 16 || installed.contains(key),
                          !FileManager.default.fileExists(atPath: folder.appendingPathComponent(key + ".source").path) else { throw LoomOverrideError("Reserved id, local project or full catalog") }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try bytes.write(to: folder.appendingPathComponent(key + ".tgskin"), options: .atomic)
                } else if let id, !action.isEmpty {
                    let creating = action == "create"
                    guard !creating || installed.count < 16 else { throw LoomOverrideError("Full skin catalog") }
                    let key = creating ? "local-" + UUID().uuidString.lowercased() : id
                    let bytes: Data
                    if let files { bytes = try compiler.packSkinFolder(files) }
                    else if creating && (id == "builtin" || Self.isOfficial(id)) {
                        bytes = try compiler.editSkin(Data(), fields: ["skin": key, "title": name, "template": id == "builtin" ? "desktop-base" : id])
                    } else {
                        let original = try packageBytes(id, folder: folder)
                        bytes = creating || action == "rename" ? try compiler.editSkin(original, fields: ["skin": key, "title": name]) : original
                    }
                    let sources = try compiler.skinFolder(bytes)
                    let packed = try compiler.packSkinFolder(sources)
                    (package, layers) = try compileLayers(packed, official: false, folder: folder)
                    guard package.manifest.id == key, !package.manifest.abstract, !Self.isOfficial(key) else { throw LoomOverrideError("Invalid skin identity") }
                    #if !APP_STORE
                    if let resolver, let problem = SkinReview(package: package, resolver: resolver, compiler: compiler).failures().values.first {
                        throw LoomOverrideError(problem)
                    }
                    #endif
                    if action == "export", let url {
                        try packed.write(to: url, options: .atomic)
                        return DispatchQueue.main.async { finish() }
                    }
                    staged = try SkinProject(package, files: sources, folder: folder)
                } else if let id {
                    (package, layers) = try readLayers(id, folder: folder, remembering: true)
                } else { throw LoomOverrideError("Missing skin") }
                guard !ticket.isCancelled else { return }
                let images = prepare(package.assets)
                let runtime = Self.runtime(package, source: folder.appendingPathComponent(package.manifest.id + ".tgskin"))
                for name in runtime.icons?.names ?? [] where !ticket.isCancelled { _ = runtime.icons?.image(named: name) }
                DispatchQueue.main.async { [self, staged] in
                    guard generation == sequence else { return finish() }
                    if action.isEmpty { return switchTo(runtime, images: images) { self.storeLaunchPackage(package, layers: layers) } }
                    if action == "save" && project !== editing { return finish(LoomOverrideError("Skin project closed")) }
                    if staged != nil, action != "save", project?.dirty == true, context != nil || project?.id == id {
                        return finish(LoomOverrideError("Save your changes in Loom Developer first."))
                    }
                    do { try staged?.commit() } catch { return finish(error) }
                    let key = package.manifest.id
                    if !Self.isOfficial(key), !installed.contains(key) { defaults.set(installed + [key], forKey: domain + ".installed") }
                    func updateProject() {
                        guard let staged else { return }
                        if let context { LoomDeveloperWindow.openSkin(context: context, project: staged) }
                        else { LoomDeveloperWindow.updateSkin(key, staged) }
                    }
                    if action == "rename", selected?.manifest.id != key {
                        record(package.manifest, package.preview)
                        updateProject()
                        return finish()
                    }
                    switchTo(runtime, images: images) {
                        self.storeLaunchPackage(package, layers: layers)
                        updateProject()
                    }
                }
            } catch { DispatchQueue.main.async { finish(error) } }
        }
    }

    public func manage(_ action: String, id: String, name: String, context: (any AccountContextProtocol)?, window: AnyObject?) {
        guard Self.isAvailable, !busy, let folder else { return }
        if action == "import", let window { return choosePackage(in: window) }
        guard LoomScreenResolver.isValidScreenId(id), action == "create" ? id == "builtin" || Self.isOfficial(id) || imported.contains(id) : imported.contains(id) && !Self.isOfficial(id) else { return }
        if project?.dirty == true && (project?.id == id || action == "create" || action == "edit") {
            refusal = (id, "Save your changes in Loom Developer first.")
            return notify()
        }
        switch action {
        case "delete":
            do {
                for ext in ["tgskin", "source"] {
                    let url = folder.appendingPathComponent(id + "." + ext)
                    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                }
                defaults.set(imported.filter { $0 != id }, forKey: domain + ".installed")
                available.removeAll { $0.id == id }
                previews[id] = nil
                refusal = nil
                LoomDeveloperWindow.updateSkin(id, nil)
                if selectedID == id || selected?.manifest.id == id { load("builtin") } else { notify() }
            } catch { refusal = Self.refused(id, error); notify() }
        case "export":
            let request = PlatformSavePanelRequest(nameFieldStringValue: (available.first { $0.id == id }?.name.replacingOccurrences(of: "/", with: "-") ?? id) + ".tgskin", allowedFileExtensions: ["tgskin"])
            FeatureFilePanelsHooks.askWhereToSave(request, host: window.map { .sheet(window: $0) } ?? .modal, for: (window as? PlatformWindow) ?? InputDataUIHooks.mainWindow()) { [weak self] result in
                if let self, let url = result.value, !self.busy, self.imported.contains(id) { self.load(id, url: url, action: action) }
            }
        case "edit", "create", "rename": load(id, action: action, name: name, context: action == "rename" ? nil : context)
        default: break
        }
    }

    func save(_ project: SkinProject, path: String, text: String, completion: @escaping (String?) -> Void) {
        guard !busy, project === self.project, imported.contains(project.id), project.files[path] != nil else { return completion("Skin unavailable") }
        load(project.id, action: "save", files: project.files.merging([path: text]) { $1 }, completion: completion)
    }

    static func refused(_ id: String, _ error: Error) -> (id: String, message: String) {
        let message = LoomCompilerXPCInterface.boundedDiagnostic(String(describing: error))
        NSLog("Loom skin %@ was refused: %@", id, message)
        return (id, message)
    }

    public func importPackage(from url: URL) {
        guard url.isFileURL, !busy else { return }
        load(nil, url: url, action: "import")
    }

    public func observeCatalog(_ update: @escaping (Value) -> Void) -> () -> Void {
        guard Self.isAvailable else { return {} }
        let token = UUID()
        observers[token] = update
        if !busy, !catalogLoaded { load(nil) } else { notify() }
        if !catalogLoaded, let folder {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let listed = Self.officialIDs.compactMap { listing($0, folder: folder) }.filter { !$0.manifest.abstract }
                DispatchQueue.main.async { [self] in
                    for skin in listed where !available.contains(where: { $0.id == skin.manifest.id }) { record(skin.manifest, skin.preview) }
                    notify()
                }
            }
        }
        precompileOthers()
        return { [weak self] in self?.observers[token] = nil }
    }

    public func choose(_ id: String) {
        guard Self.isAvailable, id == "builtin" || available.contains(where: { $0.id == id }) else { return }
        if id == (selected?.manifest.id ?? "builtin"), let selection {
            selection.cancel()
            sequence += 1
            (self.selection, busy) = (nil, false)
            notify()
        } else { load(id) }
    }

    public func choosePackage(in window: AnyObject) {
        guard Self.isAvailable else { return }
        let request = PlatformOpenPanelRequest(canChooseDirectories: true, allowsMultipleSelection: false, allowedFileExtensions: ["tgskin"])
        Platform.current.filePanels.open(request, host: .sheet(window: window)) { [weak self] result in
            if let url = result.value?.first { self?.importPackage(from: url) } else { FeatureFilePanelsHooks.announceFailure(of: result, for: (window as? PlatformWindow) ?? InputDataUIHooks.mainWindow()) }
        }
    }
}

#if !APP_STORE

extension TelegramSkins {
    typealias SkinResult = () throws -> Any
    private static let draftHistory = LoomDraftHistory()

    func perform(_ method: DeveloperMethod, params: [String: String], drafts: DeveloperDirectory, complete: @escaping (SkinResult) -> Void) throws {
        guard let folder, let resolver else { throw DeveloperBridgeError("unavailable", "This profile has no skin directory.") }
        if method == .skin_reset {
            let saved = selectedID
            return complete { self.load(saved); return ["selected": saved] }
        }
        guard !editing else { throw DeveloperBridgeError("busy", "Wait for the previous skin operation to finish.") }
        editing = true
        let generation = sequence, installed = Self.officialIDs + imported.prefix(16)
        let current = selectedID, active = selected?.manifest.id ?? "builtin", preview = previewing, opened = project
        queue.async { [self] in
            let result: SkinResult
            do {
                let files = try drafts.files(allowed: { $0.hasSuffix(".tgskin") }, descend: { _ in false })
                let names = files.map { String($0.dropLast(7)) }.sorted()
                switch method {
                case .skin_list:
                    result = { ["selected": current, "active": active, "previewing": preview ?? NSNull(), "installed": ["builtin"] + installed,
                                "official": Self.officialIDs, "drafts": names, "project": opened?.id ?? NSNull()] as [String: Any] }
                case .skin_contracts: result = try contracts(params, drafts: drafts, names: names, installed: installed, folder: folder)
                case .skin_delete: result = try delete(params["skin"] ?? "", drafts: drafts, names: names)
                default:
                    result = try prepareOperation(method, params, drafts: drafts, names: names, installed: installed,
                                                  folder: folder, resolver: resolver, generation: generation, preview: preview, opened: opened)
                }
            } catch { result = { throw DeveloperBridgeError("skin_refused", String(describing: error)) } }
            DispatchQueue.main.async { self.editing = false; complete(result) }
        }
    }

    private func delete(_ id: String, drafts: DeveloperDirectory, names: [String]) throws -> SkinResult {
        guard names.contains(id) else { throw LoomOverrideError("Only your private drafts from loom_skin_list can be deleted.") }
        return { [self] in
            try drafts.remove(id + ".tgskin")
            Self.draftHistory.remove(drafts.url.appendingPathComponent(id + ".tgskin"))
            guard previewing == id else { return ["deleted": id] }
            let saved = selectedID
            load(saved)
            return ["deleted": id, "selected": saved]
        }
    }

    private func contracts(_ params: [String: String], drafts: DeveloperDirectory, names: [String], installed: [String], folder: URL) throws -> SkinResult {
        var owners = [String: String]()
        if let id = params["skin"], id != "builtin" {
            let data: Data
            if names.contains(id) { data = try drafts.read(id + ".tgskin", limit: LoomSkinPackage.maxInput) }
            else if installed.contains(id) { data = try packageBytes(id, folder: folder) }
            else { throw LoomOverrideError("Choose a draft or an installed skin from loom_skin_list.") }
            owners = try compileLayers(data, official: Self.isOfficial(id) && !names.contains(id), folder: folder).package.implementations ?? [:]
        }
        let words = (params["query"] ?? "").lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        let matches = LoomSkinContracts.all.values.filter { contract in
            let text = (LoomSkinContracts.path(contract.name) + [contract.family, contract.summary]).joined(separator: " ").lowercased()
            return words.allSatisfy { text.contains($0) }
        }.sorted { lhs, rhs in
            func rank(_ name: String) -> Int { words.contains(name.lowercased()) ? 0 : words.contains { name.lowercased().contains($0) } ? 1 : 2 }
            return (rank(lhs.name), lhs.family, lhs.name) < (rank(rhs.name), rhs.family, rhs.name)
        }
        let listed: [[String: Any]] = matches.prefix(40).map { contract in
            var entry: [String: Any] = ["name": contract.name, "family": contract.family, "version": contract.version,
                                        "signature": contract.name + "(" + contract.parameters.joined(separator: ", ") + ")",
                                        "events": contract.events, "ids": contract.ids, "roles": contract.roles,
                                        "protected": contract.protected, "summary": contract.summary]
            let path = LoomSkinContracts.path(contract.name), link = LoomSkinContracts.links[contract.name]
            entry["path"] = Array(path.reversed())
            let details: [String: Any?] = ["base": link?.base, "variant": link?.variant, "map": link?.map,
                                           "component": link?.component, "allowedValues": link?.allowedValues]
            entry.merge(details.compactMapValues { $0 }) { $1 }
            entry["derived"] = LoomSkinContracts.derived.filter { LoomSkinContracts.links[$0]?.base == contract.name }
            if params["skin"] != nil { entry["implementedBy"] = path.compactMap { owners[$0] }.first ?? "builtin" }
            return entry
        }
        return { ["count": matches.count, "contracts": listed] as [String: Any] }
    }

    static func problems(_ failures: [String: String], files: [String: String]) -> [[String: Any]] {
        failures.keys.sorted().map { key in
            let message = failures[key] ?? ""
            var entry: [String: Any] = ["key": key, "message": message]
            let component = key.hasPrefix("component.")
            let name = component ? String(key.dropFirst(10)) : key
            let replacement = files["replacements/" + name + ".loom"]
            let text = component ? files["components/" + name + ".loom"] : replacement ?? files[name + ".loom"]
            entry["kind"] = component ? (name.contains(".") ? "parent component" : "component") : text == nil ? "package" : replacement == nil ? "screen" : "replacement"
            if component || text != nil { entry["name"] = name }
            if let text, let (line, column) = location(message) {
                entry["line"] = line
                entry["column"] = column
                let lines = text.components(separatedBy: "\n")
                if line >= 1, line <= lines.count { entry["excerpt"] = String(lines[line - 1].prefix(160)) }
            }
            return entry
        }
    }

    static func location(_ message: String) -> (Int, Int)? {
        var found: (Int, Int)?
        var rest = Substring(message)
        while let colon = rest.firstIndex(of: ":") {
            let digits = rest[..<colon].reversed().prefix { $0.isNumber }
            let after = rest[rest.index(after: colon)...]
            let columnDigits = after.prefix { $0.isNumber }
            if !digits.isEmpty, !columnDigits.isEmpty, after.dropFirst(columnDigits.count).first == ":",
               let line = Int(String(digits.reversed())), let column = Int(columnDigits) {
                found = (line, column)
            }
            rest = after
        }
        return found
    }

    private func prepareOperation(_ method: DeveloperMethod, _ params: [String: String], drafts: DeveloperDirectory, names: [String],
                                  installed: [String], folder: URL, resolver: LoomScreenResolver, generation: Int, preview: String?, opened: SkinProject?) throws -> SkinResult {
        let client = compiler
        let creating = method == .skin_create || method == .skin_import
        let moving = [DeveloperMethod.skin_undo, .skin_redo, .skin_goto].contains(method)
        let editing = creating || moving || [.skin_override, .skin_add_screen, .skin_set_tokens].contains(method)
        var id = params["skin"] ?? "design-" + String(UUID().uuidString.lowercased().prefix(8))
        var fields = params
        fields["skin"] = id
        var baseline: Data?, previous: LoomSkinPackage?
        let data: Data
        if method == .skin_import {
            data = try client.editSkin(Data((params["files"] ?? params["source"] ?? "").utf8), fields: params["files"] == nil ? [:] : ["layout": "folder"])
        } else if method == .skin_create {
            if let template = params["template"], template != "empty" {
                guard installed.contains(template) else { throw LoomOverrideError("Use empty or an installed skin from loom_skin_list as the template.") }
                previous = try compileLayers(packageBytes(template, folder: folder), official: Self.isOfficial(template), folder: folder).package
            }
            data = try client.editSkin(Data(), fields: fields)
        } else {
            let original: Data
            if names.contains(id) { original = try drafts.read(id + ".tgskin", limit: LoomSkinPackage.maxInput) }
            else if installed.contains(id), !editing || (opened?.id == id && !Self.isOfficial(id)) { original = try packageBytes(id, folder: folder) }
            else { throw LoomOverrideError("Choose a private draft or open the skin in Loom Developer.") }
            if editing { previous = try compileLayers(original, official: false, folder: folder).package }
            let url = drafts.url.appendingPathComponent(id + ".tgskin")
            if moving || method == .skin_history {
                guard names.contains(id) else { throw LoomOverrideError("History is available for private drafts only.") }
                if method == .skin_history { return { Self.draftHistory.report(url, original: original) } }
            }
            baseline = original
            data = try Self.draftHistory.restore(url, original: original, method: method.rawValue, params: params, probe: { fields[$0] = $1 })
                ?? (editing ? client.editSkin(original, fields: fields) : original)
        }
        let package = try compileLayers(data, official: false, folder: folder).package
        if method == .skin_import { id = package.manifest.id }
        guard DeveloperMethod.validScreenID(id), id == package.manifest.id else {
            throw LoomOverrideError("Use a matching lowercase skin id with up to 96 characters.")
        }
        if creating && (installed.contains(id) || names.contains(id) || names.count >= 16) {
            throw LoomOverrideError("Use an unused id. Each paired client can keep 16 drafts.")
        }
        let file = id + ".tgskin", source = String(decoding: data, as: UTF8.self)
        let checks = SkinReview(package: package, resolver: resolver, compiler: client), problems = checks.failures()
        var report: [String: Any] = ["skin": id, "bytes": data.count, "formatVersion": LoomSkinPackage.formatVersion,
                                     "valid": problems.isEmpty, "failures": problems]
        report["problems"] = Self.problems(problems, files: problems.isEmpty ? [:] : (try? client.skinFolder(data)) ?? [:])
        if let parent = package.manifest.extends { report["extends"] = parent }
        let images = prepare(package.assets)
        if editing {
            report["live"] = false
            report["transaction"] = ["passed": false]
            guard problems.isEmpty else { return { report } }
            let contract = LoomSkinContracts.probes[fields["component"] ?? "Label"]
            let probe = try contract.map { try LoomComponentContracts.probe($0).0 } ?? "Text(\"Preview\")"
            let samples = try [previous, package].compactMap { value -> (Document, (LoomTheme) -> LoomUIContext)? in
                guard let value else { return nil }
                let art = prepare(value.assets)
                let doc = try fields["screen"].flatMap { value.document($0) }
                    ?? client.compile(probe, prelude: value.prelude ?? LoomPrelude.telegram, trust: .app).document
                return (doc, { theme in Self.styled(LoomUIContext(theme: theme, localize: { $0 }), package: value, images: art, restricted: true) })
            }
            func accept() throws -> Bool {
                let review = try LoomPreviewCheck.compareSamples(samples, themes: Self.snapshotContext?().1 ?? [("Day", .light), ("Night", .dark)])
                report["transaction"] = review
                report["valid"] = review["passed"]
                return review["passed"] as? Bool == true
            }
            if !creating, let opened, opened.id == id, !names.contains(id) {
                let next = try SkinProject(package, files: client.skinFolder(data), folder: folder)
                return { [self] in
                    guard project === opened, !opened.dirty, generation == sequence, !busy, imported.contains(id), !Self.isOfficial(id) else {
                        throw DeveloperBridgeError("busy", "Save any changes and reopen the skin in Loom Developer.")
                    }
                    guard try accept() else { return report }
                    try next.commit()
                    sequence += 1
                    record(package.manifest, package.preview)
                    if selectedID == id && previewing == nil {
                        activate(package, images: images)
                        report["live"] = true
                    }
                    LoomDeveloperWindow.updateSkin(id, next)
                    notify()
                    return report
                }
            }
            if method == .skin_create { report["source"] = source }
            let follows = preview == id && names.contains(id), url = drafts.url.appendingPathComponent(file)
            return { [self] in
                guard try accept() else { return report }
                report["history"] = try Self.draftHistory.save(url, original: baseline, candidate: data, method: method.rawValue, params: params) {
                    if let baseline, try drafts.read(file, limit: LoomSkinPackage.maxInput) != baseline { throw LoomOverrideError("The draft changed during validation.") }
                    try drafts.write(file, bytes: data, preservePermissions: false)
                }
                if follows, previewing == id, sequence == generation, !busy {
                    sequence += 1
                    activate(package, images: images, preview: url)
                    notify()
                    report["live"] = true
                }
                return report
            }
        }
        if method == .skin_read {
            report["source"] = source
            if let screen = params["screen"] { report["contract"] = try checks.contract(screen) }
            return { report }
        }
        if method == .skin_validate { return { report } }
        guard problems.isEmpty else {
            let detail = problems.keys.sorted().map { "\($0) — \(problems[$0] ?? "")" }.joined(separator: "\n")
            throw LoomOverrideError("Fix the draft before preview or export. " + detail)
        }
        if method == .skin_export {
            let files = try client.skinFolder(data)
            return { ["folder": id, "files": files] }
        }
        if method == .skin_screenshot {
            let samples = try (params["screens"] ?? "").components(separatedBy: ",").map(checks.sample)
            return { try checks.render(samples, images: images) }
        }
        guard method == .skin_preview else { throw LoomOverrideError("Unknown skin operation.") }
        let url = (names.contains(id) ? drafts.url : folder).appendingPathComponent(file)
        return { [self] in
            guard sequence == generation, !busy else { throw LoomOverrideError("The selection changed. Retry the preview.") }
            sequence += 1
            refusal = nil
            activate(package, images: images, preview: url)
            previewing = names.contains(id) ? id : nil
            notify()
            return ["preview": id, "temporary": true, "follows": names.contains(id)] as [String: Any]
        }
    }
}
#endif
