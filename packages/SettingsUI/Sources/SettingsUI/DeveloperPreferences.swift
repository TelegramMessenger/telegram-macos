import InputDataUI
import Foundation; import LoomUI; import PlatformServices
import SwiftSignalKit
import TelegramCore
import ApiCredentials
import NetworkPrimitives
import TelegramContext
import TelegramUtils
import AccountResetSupport
import InAppSettings
import LoomCore; import LoomTools
import AssistantStudio
import LoomUpdates; import LoomTelegramAPI

#if DEBUG
private let developerIsDebugBuild = true
private var simulatesSpeedLimit: Bool { NetworkSpeedLimitDebug.simulatesPremiumWait }
#else
private let developerIsDebugBuild = false
private let simulatesSpeedLimit = false
#endif

public enum DeveloperLoomUpdates {
    public static var status: (() -> (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]))?
}

public enum DeveloperLoomTools {
    public static var showsDeveloper = false, showsInGeneralSettings = false
    public static var openMockups, resetOverrides: (() -> Void)?
    fileprivate static var recheckPermissions: (() -> Void)?
    public static var recordingEnabled = false { didSet { if !recordingEnabled { stopRecording?() } } }
    public static var stopRecording: (() -> Void)?
    public static var inspector: (() -> (enabled: Bool, input: Bool))?
    public static var setInspector: ((_ enabled: Bool, _ input: Bool) -> Void)?
}

final class DeveloperPreferences: LoomAppDataHost, LoomBoundLibrary {
    private let context: any AccountContextProtocol
    static let defaultsKeys = ["remoteVideo": "CallsRemoteSoftwareVideo", "remoteAudio": "CallsRemoteOpusAudio", "compactMemory": "CompactMemoryAllocator"]
    var defaults = defaultsKeys.mapValues { UserDefaults.settings.object(forKey: $0) as? Bool ?? true }
    let changes = ValuePromise(0, ignoreRepeated: true)
    let resetDisposable = MetaDisposable()
    private var revision = 0

    func changed() { revision += 1; changes.set(revision) }
    deinit { resetDisposable.dispose() }
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    func attach(_ screen: LoomScreenController) { _ = screen.hostObject("developer.settings") { self } }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard request.operation == .developerSettings else { return {} }
        let disposable = combineLatest(queue: .mainQueue(),
            context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.loggingSettings]),
            context.engine.developerNetworkSettings(),
            self.changes.get()
        ).start(next: { [weak self, context] sharedData, networkSettings, _ in
            let logging = sharedData.entries[SharedDataKeys.loggingSettings]?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings
            let inspector = DeveloperLoomTools.inspector?()
            let updates = DeveloperLoomUpdates.status?()
            let status: [String: Value] = [
                "ready": .bool(true),
                "logs": .bool(logging.logToFile),
                "animateInputEmoji": .bool(DeviceSettings.animateInputEmoji),
                "nativeGraphicContext": .bool(DeviceSettings.useNativeGraphicContext),
                "freshLogin": .bool(DeveloperFreshLogin.isEnabled),
                "debugWebApp": .bool(DeviceSettings.debugWebApp),
                "downloads": networkSettings.useExperimentalDownload.map(Value.bool) ?? .null,
                "showPeerId": .bool(DeviceSettings.canViewPeerId),
                "showRedraws": .bool(LoomView.showsRedraws),
                "newsSkipReadHistory": .bool(DeviceSettings.newsSkipReadHistory),
                "accessibilityTree": .bool(DeviceSettings.accessibilityTreeEnabled),
                "newsFeed": .bool(newsFeedApiIsAvailable),
                "debug": .bool(developerIsDebugBuild), "simulateSpeedLimit": .bool(simulatesSpeedLimit),
                "loomTools": .bool(DeveloperLoomTools.showsDeveloper),
                "loomMockups": .bool(DeveloperLoomTools.openMockups != nil),
                "loomOverrides": .bool(DeveloperLoomTools.resetOverrides != nil),
                "loomPermissions": .bool(DeveloperLoomTools.recheckPermissions != nil),
                "recording": .bool(DeveloperLoomTools.recordingEnabled),
                "inspector": inspector.map { Value.record(["enabled": .bool($0.enabled), "input": .bool($0.input)]) } ?? .null,
                "loomUpdates": updates.map { status in .record([
                        "flavour": .string(status.flavour),
                        "appBuild": .string(status.appBuild),
                        "revision": .int(Int(status.revision)),
                        "screenCount": .int(status.screenCount),
                        "rejected": .record(status.rejected.mapValues(Value.string)),
                ]) } ?? .null,
            ].merging((self?.defaults ?? [:]).mapValues(Value.bool)) { status, _ in status }
            update(.record(status))
        })
        return { disposable.dispose() }
    }

    private func set(_ key: String, on: Bool) {
        switch key {
        case "logs":
            MTLogSetEnabled(on)
            _ = updateLoggingSettings(accountManager: context.sharedContext.accountManager) { $0.withUpdatedLogToFile(on) }.start()
            Logger.shared.logToConsole = false
            Logger.shared.logToFile = on
        case "animateInputEmoji": if DeviceSettings.animateInputEmoji != on { DeviceSettings.toggleAnimateInputEmoji() }
        case "nativeGraphicContext": if DeviceSettings.useNativeGraphicContext != on { DeviceSettings.toggleNativeGraphicContext() }
        case "remoteVideo", "remoteAudio", "compactMemory":
            defaults[key] = on
            UserDefaults.settings.set(on, forKey: Self.defaultsKeys[key] ?? "")
        case "debugWebApp": if DeviceSettings.debugWebApp != on { DeviceSettings.toggleDebugWebApp() }
        #if DEBUG
        case "simulateSpeedLimit":
            if on { context.account.network.resetNetworkSpeedLimitToasts() }
            NetworkSpeedLimitDebug.simulatesPremiumWait = on
        #endif

        case "downloads": break
        case "showPeerId": DeviceSettings.canViewPeerId = on
        case "showRedraws": LoomView.showsRedraws = on
        case "newsSkipReadHistory": DeviceSettings.newsSkipReadHistory = on
        case "recording" where developerIsDebugBuild: DeveloperLoomTools.recordingEnabled = on
        case "inspector", "inspectorInput":
            guard developerIsDebugBuild, let current = DeveloperLoomTools.inspector?() else { return }
            let enabled = key == "inspector" ? on : current.enabled
            let input = key == "inspectorInput" ? on : current.input
            if !enabled { DeveloperLoomTools.recordingEnabled = false }
            DeveloperLoomTools.setInspector?(enabled, input)
        case "accessibilityTree":
            DeviceSettings.accessibilityTreeEnabled = on
            Platform.accessibilityTreeEnabled = DeviceSettings.accessibilityTreeEffective
        default: return
        }
        changed()
    }

    func perform(_ request: LoomActionRequest, call: LoomCall) {
        switch request.fields {
        case .developerSet(let key, let on): set(key, on: on)
        case .developerLogs:
            if let logs = ApiEnvironment.logsURL { Platform.current.workspace.activateFileViewerSelecting([logs]) }
        case .developerPlugins: (context as? LoomUIContextProviding)?.loomUI.context.libraries.callAction("navigate.plugins", [], call)
        case .developerMockups: DeveloperLoomTools.openMockups?()
        case .developerWorkspace: LoomDeveloperWindow.open(context: context)
        case .developerOverrides: DeveloperLoomTools.resetOverrides?()
        case .developerPermissions: DeveloperLoomTools.resetPermissions()
        case .developerCrash: fatalError()
        case .developerAccount(let testing): context.sharedContext.beginNewAuth(testingEnvironment: testing)
        case .developerUpdates(let texts): context.engine.addSampleUpdates(texts.compactMap(\.asString))
        case .developerPublish(let category, let report):
            if category == "Accessibility" {
                Platform.current.pasteboard.copy(report)
            }
            Logger.shared.log(category, report)
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case .developerReset(let kind): reset(includingCache: kind == "databaseAndCache", call: call)
        case .developerFreshLogin(let fresh): freshLogin(fresh, call: call)
        case .developerMemory: call.reply(layerMemorySnapshot())
        case .developerAudit: call.reply(accessibility())
        default: call.fail(.string("unsupported"))
        }
    }

    private func accessibility() -> Value {
        let windows = windowContents().compactMap { $0.appKitView?.window }.filter { $0.isVisible }
        let issues: [Value] = windows.flatMap { window in
            let windowClass = String(describing: type(of: window))
            return (window.contentView.map(Platform.current.accessibility.audit) ?? []).map { issue -> Value in
                .record(["title": .string(window.title), "windowClass": .string(windowClass), "issue": .string(issue)])
            }
        }
        return .record(["windowCount": .int(windows.count), "issues": .list(issues)])
    }

    private func reset(includingCache: Bool, call: LoomCall) {
        call.waiveTimeout()
        let action: DeveloperAppReset = includingCache ? .databaseAndCache : .database
        guard let backupStore = developerResetBackupStore(context: context) else { return call.fail(.string("loginNotPreserved")) }
        resetDisposable.set((context.engine.developerAccountBackupData()
        |> mapToSignal { [context] in saveDeveloperAppResetBackup($0, store: backupStore, accountManager: context.sharedContext.accountManager) }
        |> deliverOnMainQueue).start(next: { [context] saved in
            guard saved else { return call.fail(.string("notSaved")) }
            do {
                try action.performAndRelaunch(accountBasePath: context.account.basePath, backupStore: backupStore, relaunch: Platform.current.application.relaunchAfterExit)
                call.reply()
            } catch {
                call.fail(.string("relaunch"))
            }
        }))
    }

    private func freshLogin(_ on: Bool, call: LoomCall) {
        call.waiveTimeout()
        if !on || DeveloperFreshLogin.hasTemplate(accountBasePath: context.account.basePath) {
            return relaunchForDeveloperFreshLogin(on, call: call)
        }
        guard let backupStore = developerResetBackupStore(context: context) else { return call.fail(.string("notPreserved")) }
        resetDisposable.set((context.engine.developerAccountBackupData()
        |> mapToSignal { [context] backupData in
            DeveloperFreshLogin.saveTemplate(backupData, store: backupStore, accountBasePath: context.account.basePath, accountManager: context.sharedContext.accountManager)
        }
        |> deliverOnMainQueue).start(next: { saved in
            guard saved else { return call.fail(.string("notPreserved")) }
            relaunchForDeveloperFreshLogin(true, call: call)
        }))
    }
}

private func developerResetBackupStore(context: any AccountContextProtocol) -> DeveloperAppResetBackupStore? {
    guard let parameters = context.sharedContext.appEncryptionValue.decrypt(), let key = EngineValueBoxEncryptionParameters.Key(data: parameters.key), let salt = EngineValueBoxEncryptionParameters.Salt(data: parameters.salt) else {
        return nil
    }
    var previous: EngineValueBoxEncryptionParameters.Previous?
    if let previousKey = parameters.previousKey.flatMap(EngineValueBoxEncryptionParameters.Key.init(data:)), let previousSalt = parameters.previousSalt.flatMap(EngineValueBoxEncryptionParameters.Salt.init(data:)) {
        previous = EngineValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt)
    }
    return DeveloperAppResetBackupStore(accountBasePath: context.account.basePath, accountId: context.account.id, encryptionParameters: EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt, previous: previous))
}

private func relaunchForDeveloperFreshLogin(_ on: Bool, call: LoomCall) {
    UserDefaults.settings.set(on, forKey: DeveloperFreshLogin.defaultsKey)
    UserDefaults.settings.synchronize()
    do {
        try Platform.current.application.relaunchAfterExit()
        exit(0)
    } catch {
        call.fail(.string("relaunch"))
    }
}

private extension TelegramEngine {
    func developerNetworkSettings() -> Signal<NetworkSettings, NoError> {
        data.subscribe(EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.networkSettings)) |> map {
            $0?.get(NetworkSettings.self) ?? .defaultSettings
        }
    }

    func addSampleUpdates(_ texts: [String]) {
        let now = Int32(Date().timeIntervalSince1970)
        _ = messages.insertLocalMessages(texts.enumerated().map { index, text in
            let attributes: [EngineMessage.Attribute] = text.firstIndex(of: "\n").map { [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< text[..<$0].utf16.count, type: .Bold), MessageTextEntity(range: 0 ..< text[..<$0].utf16.count, type: .Custom(type: AppUpdateMessage.entityType))])] } ?? []
            return EngineLocalMessage(peerId: servicePeerId, timestamp: now - Int32(texts.count - index), authorId: servicePeerId, flags: [.Incoming], text: text, attributes: attributes)
        }).start()
    }

    func developerAccountBackupData() -> Signal<AccountBackupData?, NoError> { accountBackupData(postbox: account.postbox) }
}

private func windowContents() -> [LoomHost] {
    Platform.current.application.openWindows.compactMap { ($0 as? PlatformWindow)?.contentHost as? LoomHost }
}

private func layerMemorySnapshot() -> Value {
    let footprint: Value = Platform.current.processUsage.memoryBytes.map(Value.int) ?? .null
    #if canImport(AppKit) && !LOOM_PORTABLE
    struct LayerKind: Hashable {
        let owner: String
        let contents: String
    }
    var byOwner: [LayerKind: (count: Int, bytes: Int)] = [:]
    var mismatches = Set<ObjectIdentifier>()
    var convertedBytes = 0
    var invalidFrames = 0
    var layerCount = 0
    var totalBytes = 0

    var layers = windowContents().compactMap(\.appKitView).flatMap { view in
        [view.layer].compactMap { $0 }.map { ($0, view.window?.colorSpace?.cgColorSpace ?? currentDisplayColorSpace()) }
    }
    while let (layer, space) = layers.popLast() {
        layerCount += 1
        guard LoomRuntimeLimits.isSane(layer.frame), LoomRuntimeLimits.isSane(layer.bounds) else {
            invalidFrames += 1
            continue
        }
        if let contents = layer.contents {
            let object = contents as AnyObject
            let bytes: Int
            let kind: String
            if CFGetTypeID(object) == LoomPixelImage.typeID {
                let image = object as! LoomPixelImage
                bytes = image.bytesPerRow * image.height
                if let space, image.width * image.height >= 4096, image.colorSpace != space {
                    if mismatches.insert(ObjectIdentifier(image)).inserted { convertedBytes += image.width * image.height * 8 }
                    kind = "image " + (image.colorSpace?.name as String? ?? "untagged")
                } else { kind = "image" }
            } else {
                let pixels = LoomRuntimeLimits.bitmap(width: layer.bounds.width, height: layer.bounds.height, scale: layer.contentsScale, rounding: .down)
                bytes = pixels.map { $0.width * $0.height * 4 } ?? 0
                kind = String(describing: type(of: object))
            }
            if bytes > 0 {
                let owner = layer.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
                let key = LayerKind(owner: owner, contents: kind)
                byOwner[key, default: (0, 0)].count += 1
                byOwner[key, default: (0, 0)].bytes += bytes
                totalBytes += bytes
            }
        }
        layers += (layer.sublayers ?? []).map { ($0, space) }
    }

    var mallocStats = malloc_statistics_t()
    malloc_zone_statistics(nil, &mallocStats)

    return .record([
        "invalidFrames": .int(invalidFrames), "conversionBytes": .int(convertedBytes),
        "footprint": footprint,
        "mallocUsed": .int(Int(mallocStats.size_in_use)),
        "mallocAllocated": .int(Int(mallocStats.size_allocated)),
        "layerBytes": .int(totalBytes),
        "layerCount": .int(layerCount),
        "groups": .list(byOwner.map { key, entry in
            .record(["owner": .string(key.owner), "contents": .string(key.contents), "bytes": .int(entry.bytes), "count": .int(entry.count)])
        }),
    ])
    #else
    return .record(["footprint": footprint, "groups": .list([])])
    #endif
}

extension DeveloperLoomTools {
    private struct Capability: Hashable {
        let kind: String
        let id: String

        var triggers: Bool { kind != "store" }

        var order: Int {
            ["read", "write", "links", "navigate", "app", "store"].firstIndex(of: kind) ?? 6
        }
    }

    private final class Approval {
        let source: String
        let capabilities: Set<Capability>

        init(source: String, capabilities: Set<Capability>) {
            self.source = source
            self.capabilities = capabilities
        }
    }

    private static let engineLibraries: Set<String> = ["audio", "events", "finder", "format", "g3d", "inbox", "journal", "mock", "motion", "p2d", "scroll", "text", "time", "ui"]
    private static let navigation: Set<String> = ["ui.push", "ui.open", "finder.open"]
    private static let webLibraries: Set<String> = ["webApp", "webGame", "webTransfer", "webpage", "website"]
    private static let webWords = ["url", "link", "fetch", "http", "web"]
    private static let persistedKey = "LoomEditorPermissions.v1"
    private static let approvals = NSMapTable<AnyObject, Approval>.weakToStrongObjects()
    private static var session = Set<String>()

    public static func installPermissions(present: @escaping (LoomConsentSubject, [String: Value], @escaping () -> Void) -> Void, recheck: @escaping () -> Void) {
        recheckPermissions = recheck
        LoomEditorConsent.installed = LoomEditorConsent(check: check, review: { editor, document, source, approved in
            let found = capabilities(document)
            let required = Set(found.filter(\.triggers))
            let configuration = editor.configuration
            let state: [String: Value] = [
                "origin": .string(configuration.title + " · " + origin(configuration)),
                "grants": .list(found.map { .record(["kind": .string($0.kind), "id": .string($0.id)]) }),
            ]
            present(editor, state) {
                approve(key(source, required), consentKey: configuration.consentKey)
                approved()
            }
        })
    }

    private static func capabilities(_ document: Document) -> [Capability] {
        var found = Set<Capability>()
        var features = Set<String>()
        for name in document.functions {
            guard let dot = name.firstIndex(of: ".") else { continue }
            let library = String(name[..<dot])
            if let source = TelegramReadSource(rawValue: name) {
                let permission = source.permission.rawValue
                found.insert(Capability(kind: "read", id: permission.hasSuffix(".read") ? String(permission.dropLast(".read".count)) : permission))
            } else if let operation = TelegramWriteOperation(rawValue: name) {
                found.insert(Capability(kind: "write", id: operation.permission.rawValue))
            } else if library == "store" {
                found.insert(Capability(kind: "store", id: "store"))
            } else if navigation.contains(name) {
                found.insert(Capability(kind: "navigate", id: "navigate"))
            } else if engineLibraries.contains(library) {
                continue
            } else if library == "navigate" {
                found.insert(name == "navigate.link" ? Capability(kind: "links", id: "links") : Capability(kind: "navigate", id: "navigate"))
            } else if webLibraries.contains(library) || webWords.contains(where: name.lowercased().contains) {
                found.insert(Capability(kind: "links", id: "links"))
            } else {
                features.insert(library)
            }
        }
        if !features.isEmpty {
            found.insert(Capability(kind: "app", id: features.sorted().joined(separator: ", ")))
        }
        return found.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    private static func check(_ editor: LoomConsentSubject, _ document: Document, _ source: String) -> LoomEditorConsentState {
        let found = Set(capabilities(document))
        let required = found.filter(\.triggers)
        let configuration = editor.configuration
        if required.isEmpty || configuration.trustedSource == source || isApproved(key(source, required), consentKey: configuration.consentKey) {
            approvals.setObject(Approval(source: source, capabilities: found), forKey: editor)
            return .allowed
        }
        if let previous = approvals.object(forKey: editor), required.isSubset(of: previous.capabilities), isEdit(of: previous.source, source) {
            approvals.setObject(Approval(source: source, capabilities: previous.capabilities.union(found)), forKey: editor)
            return .allowed
        }
        return .blocked(title: L.loomDeveloper.consentBlockedTitle, detail: L.loomDeveloper.consentBlockedDetail)
    }

    private static func origin(_ configuration: LoomEditorConfiguration) -> String {
        if configuration.consentKey != nil { return L.loomDeveloper.consentOriginDemo(LoomDeveloperDemoRunner.repository) }
        if configuration.trustedSource != nil { return L.loomDeveloper.consentOriginScreen }
        return L.loomDeveloper.consentOriginTyped
    }

    private static func key(_ source: String, _ capabilities: Set<Capability>) -> String {
        LoomUpdateFormat.sha256(Data(source.utf8)) + "|" + capabilities.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map { $0.kind + ":" + $0.id }.joined(separator: ",")
    }

    private static func isApproved(_ key: String, consentKey: String?) -> Bool {
        session.contains(key) || consentKey.map { persisted[$0] == key } == true
    }

    private static func approve(_ key: String, consentKey: String?) {
        if let consentKey {
            var values = persisted
            values[consentKey] = key
            UserDefaults.settings.set(values, forKey: persistedKey)
        } else {
            session.insert(key)
        }
    }

    private static var persisted: [String: String] {
        UserDefaults.settings.dictionary(forKey: persistedKey) as? [String: String] ?? [:]
    }

    private static func isEdit(of old: String, _ new: String) -> Bool {
        let before = Array(old.utf16)
        let after = Array(new.utf16)
        let limit = min(before.count, after.count)
        var prefix = 0
        while prefix < limit, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] { suffix += 1 }
        let changed = max(before.count, after.count) - prefix - suffix
        return changed <= max(400, before.count / 4)
    }

    fileprivate static func resetPermissions() {
        guard let recheckPermissions else { return }
        session.removeAll()
        approvals.removeAllObjects()
        UserDefaults.settings.removeObject(forKey: persistedKey)
        recheckPermissions()
    }
}
