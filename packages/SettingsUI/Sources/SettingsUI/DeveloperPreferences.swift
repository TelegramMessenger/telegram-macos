import Cocoa
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import ApiCredentials
import MtProtoKit
import Postbox
import TelegramContext
import TelegramUtils
import FoundationUtils
import AccountResetSupport
import InAppSettings
import LoomCore
import LoomTelegramAPI

#if DEBUG
private let developerIsDebugBuild = true
private var simulation: (speed: Bool, freeze: Bool, limited: Bool) { (NetworkSpeedLimitDebug.simulatesPremiumWait, SimBindDebug.simulatesFreeze, SimBindDebug.simulatesLimited) }
#else
private let developerIsDebugBuild = false
private let simulation = (speed: false, freeze: false, limited: false)
#endif

public enum DeveloperLoomUpdates {
    public static var status: (() -> (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]))?
}

public enum DeveloperLoomTools {
    public static var showsDeveloper = false
    public static var showsInGeneralSettings = false
    public static var openMockups: (() -> Void)?
    public static var resetOverrides: (() -> Void)?
    public static var resetPermissions: (() -> Void)?
    public static var recordingEnabled = false { didSet { if !recordingEnabled { stopRecording?() } } }
    public static var stopRecording: (() -> Void)?
    public static var inspector: (() -> (enabled: Bool, input: Bool))?
    public static var setInspector: ((_ enabled: Bool, _ input: Bool) -> Void)?
}

final class DeveloperPreferences: LoomAppDataHost {
    private let context: any AccountContextProtocol
    static let defaultsKeys = ["remoteVideo": "CallsRemoteSoftwareVideo", "remoteAudio": "CallsRemoteOpusAudio", "compactMemory": "CompactMemoryAllocator"]
    var defaults = defaultsKeys.mapValues { UserDefaults.standard.object(forKey: $0) as? Bool ?? true }
    var engine: NetworkEngineKind = .mtProtoKit
    let changes = ValuePromise(0, ignoreRepeated: true)
    let resetDisposable = MetaDisposable()
    private var revision = 0

    func changed() { revision += 1; changes.set(revision) }
    deinit { resetDisposable.dispose() }
    init(_ context: any AccountContextProtocol) { self.context = context }

    func observe(_ request: LoomReadRequest, call _: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        guard request.operation == .developerSettings else { return {} }
        let disposable = combineLatest(queue: .mainQueue(),
            context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.loggingSettings, SharedDataKeys.networkEngineSettings]),
            context.engine.developerNetworkSettings(),
            self.changes.get()
        ).start(next: { [weak self, context] sharedData, networkSettings, _ in
            let logging = sharedData.entries[SharedDataKeys.loggingSettings]?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings
            let networkEngine = sharedData.entries[SharedDataKeys.networkEngineSettings]?.get(NetworkEngineSettings.self) ?? NetworkEngineSettings.defaultSettings
            self?.engine = networkEngine.engine
            let inspector = DeveloperLoomTools.inspector?()
            let updates = DeveloperLoomUpdates.status?()
            update(.record([
                "ready": .bool(true),
                "logs": .bool(logging.logToFile),
                "animateInputEmoji": .bool(FastSettings.animateInputEmoji),
                "nativeGraphicContext": .bool(FastSettings.useNativeGraphicContext),
                "remoteVideo": .bool(self?.defaults["remoteVideo"] ?? true),
                "remoteAudio": .bool(self?.defaults["remoteAudio"] ?? true),
                "compactMemory": .bool(self?.defaults["compactMemory"] ?? true),
                "freshLogin": .bool(DeveloperFreshLogin.isEnabled),
                "debugWebApp": .bool(FastSettings.debugWebApp),
                "network": networkSettings.useNetworkFramework.map(Value.bool) ?? .null,
                "engine": .string(networkEngine.engine.rawValue),
                "activeEngine": .string(context.account.network.engineKind.rawValue),
                "downloads": networkSettings.useExperimentalDownload.map(Value.bool) ?? .null,
                "showPeerId": .bool(FastSettings.canViewPeerId),
                "newsSkipReadHistory": .bool(FastSettings.newsSkipReadHistory),
                "accessibilityTree": .bool(FastSettings.accessibilityTreeEnabled),
                "newsFeed": .bool(newsFeedApiIsAvailable),
                "debug": .bool(developerIsDebugBuild), "simulateSpeedLimit": .bool(simulation.speed),
                "simulateSIMFreeze": .bool(simulation.freeze), "simulateSIMLimit": .bool(simulation.limited),
                "loomTools": .bool(DeveloperLoomTools.showsDeveloper),
                "loomMockups": .bool(DeveloperLoomTools.openMockups != nil),
                "loomOverrides": .bool(DeveloperLoomTools.resetOverrides != nil),
                "loomPermissions": .bool(DeveloperLoomTools.resetPermissions != nil),
                "recording": .bool(DeveloperLoomTools.recordingEnabled),
                "inspector": inspector.map { Value.record(["enabled": .bool($0.enabled), "input": .bool($0.input)]) } ?? .null,
                "loomUpdates": updates.map { status in .record([
                        "flavour": .string(status.flavour),
                        "appBuild": .string(status.appBuild),
                        "revision": .int(Int(status.revision)),
                        "screenCount": .int(status.screenCount),
                        "rejected": .record(status.rejected.mapValues(Value.string)),
                ]) } ?? .null,
            ]))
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
        case "animateInputEmoji": if FastSettings.animateInputEmoji != on { FastSettings.toggleAnimateInputEmoji() }
        case "nativeGraphicContext": if FastSettings.useNativeGraphicContext != on { FastSettings.toggleNativeGraphicContext() }
        case "remoteVideo", "remoteAudio", "compactMemory":
            defaults[key] = on
            UserDefaults.standard.set(on, forKey: Self.defaultsKeys[key] ?? "")
        case "debugWebApp": if FastSettings.debugWebApp != on { FastSettings.toggleDebugWebApp() }
        #if DEBUG
        case "simulateSIMFreeze": SimBindDebug.simulatesFreeze = on
        case "simulateSIMLimit": SimBindDebug.simulatesLimited = on
        case "simulateSpeedLimit":
            if on { context.account.network.resetNetworkSpeedLimitToasts() }
            NetworkSpeedLimitDebug.simulatesPremiumWait = on
        #endif

        case "network", "downloads": break
        case "showPeerId": FastSettings.canViewPeerId = on
        case "newsSkipReadHistory": FastSettings.newsSkipReadHistory = on
        case "recording" where developerIsDebugBuild: DeveloperLoomTools.recordingEnabled = on
        case "inspector", "inspectorInput":
            guard developerIsDebugBuild, let current = DeveloperLoomTools.inspector?() else { return }
            let enabled = key == "inspector" ? on : current.enabled
            let input = key == "inspectorInput" ? on : current.input
            if !enabled { DeveloperLoomTools.recordingEnabled = false }
            DeveloperLoomTools.setInspector?(enabled, input)
        case "accessibilityTree":
            FastSettings.accessibilityTreeEnabled = on
            Platform.accessibilityTreeEnabled = FastSettings.accessibilityTreeEffective
        default: return
        }
        changed()
    }

    private func changeEngine(_ name: String, call: LoomCall) {
        let engine: NetworkEngineKind = name == "rust" ? .rust : .mtProtoKit
        if self.engine == engine { return call.reply(.string("same")) }
        _ = updateNetworkEngineSettings(accountManager: context.sharedContext.accountManager) { var c = $0; c.engine = engine; return c }.start()
        let network = context.account.network
        guard engine != network.engineKind else { return call.reply(.string("same")) }
        if network.switchEngine(to: engine, reason: "developer settings") {
            changed()
            call.reply(.string("switched"))
        } else {
            call.reply(.string(network.isRustEngineDisabled ? "disabled" : "restart"))
        }
    }

    func perform(_ request: LoomActionRequest, call _: LoomCall) {
        switch request.fields {
        case .developerSet(let key, let on): set(key, on: on)
        case .developerRestart: restartApp()
        case .developerLogs:
            if let logs = ApiEnvironment.containerURL?.appendingPathComponent("logs") { Platform.current.workspace.activateFileViewerSelecting([logs]) }
        case .developerPlugins: SettingsPluginHooks.open?(context)
        case .developerMockups: DeveloperLoomTools.openMockups?()
        case .developerWorkspace: LoomDeveloperWindow.open(context: context)
        case .developerOverrides: DeveloperLoomTools.resetOverrides?()
        case .developerPermissions: DeveloperLoomTools.resetPermissions?()
        case .developerCrash: fatalError()
        case .developerAccount(let testing): context.sharedContext.beginNewAuth(testingEnvironment: testing)
        case .developerUpdates(let texts): context.engine.addSampleUpdates(texts.compactMap(\.asString))
        case .developerPublish(let category, let report):
            if category == "Accessibility" {
                Platform.current.pasteboard.clearContents()
                Platform.current.pasteboard.setString(report, forType: .string)
            }
            Logger.shared.log(category, report)
        default: break
        }
    }

    func write(_ request: LoomWriteRequest, call: LoomCall) {
        switch request.fields {
        case .developerEngine(let engine): changeEngine(engine, call: call)
        case .developerReset(let kind): reset(includingCache: kind == "databaseAndCache", call: call)
        case .developerFreshLogin(let fresh): freshLogin(fresh, call: call)
        case .developerMemory: call.reply(layerMemorySnapshot())
        case .developerAudit: call.reply(accessibility())
        default: call.fail(.string("unsupported"))
        }
    }

    private func accessibility() -> Value {
        let windows = NSApp.windows.filter { $0.isVisible }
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
                try action.performAndRelaunch(accountBasePath: context.account.basePath, backupStore: backupStore, process: appRelaunchProcess())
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
    guard let parameters = context.sharedContext.appEncryptionValue.decrypt(), let key = ValueBoxEncryptionParameters.Key(data: parameters.key), let salt = ValueBoxEncryptionParameters.Salt(data: parameters.salt) else {
        return nil
    }
    var previous: ValueBoxEncryptionParameters.Previous?
    if let previousKey = parameters.previousKey.flatMap(ValueBoxEncryptionParameters.Key.init(data:)), let previousSalt = parameters.previousSalt.flatMap(ValueBoxEncryptionParameters.Salt.init(data:)) {
        previous = ValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt)
    }
    return DeveloperAppResetBackupStore(accountBasePath: context.account.basePath, accountId: context.account.id, encryptionParameters: ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt, previous: previous))
}

private func relaunchForDeveloperFreshLogin(_ on: Bool, call: LoomCall) {
    UserDefaults.standard.set(on, forKey: DeveloperFreshLogin.defaultsKey)
    UserDefaults.standard.synchronize()
    do {
        try appRelaunchProcess().run()
        exit(0)
    } catch {
        call.fail(.string("relaunch"))
    }
}

private extension TelegramEngine {
    func developerNetworkSettings() -> Signal<NetworkSettings, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.networkSettings]) |> map { view in
            view.values[PreferencesKeys.networkSettings]?.get(NetworkSettings.self) ?? .defaultSettings
        }
    }

    func addSampleUpdates(_ texts: [String]) {
        _ = account.postbox.transaction { transaction in
            let now = Int32(Date().timeIntervalSince1970)
            let messages = texts.enumerated().map { index, text -> StoreMessage in
                let header = text.prefix(while: { $0 != "\n" }).utf16.count
                let attributes: [MessageAttribute] = [TextEntitiesMessageAttribute(entities: [
                    MessageTextEntity(range: 0 ..< header, type: .Bold),
                    MessageTextEntity(range: 0 ..< header, type: .Custom(type: AppUpdateMessage.entityType)),
                ])]
                return StoreMessage(peerId: servicePeerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                    threadId: nil, timestamp: now - Int32(texts.count - index), flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                    forwardInfo: nil, authorId: servicePeerId, text: text, attributes: attributes, media: [])
            }
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }.start()
    }

    func developerAccountBackupData() -> Signal<AccountBackupData?, NoError> { accountBackupData(postbox: account.postbox) }
}

func processFootprint() -> Int? {
    let wordSize = MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / wordSize)
    var words = [integer_t](repeating: 0, count: Int(count))
    guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint),
          task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS,
          case let index = offset / wordSize, index + 1 < min(words.count, Int(count)) else { return nil }
    return Int(UInt32(bitPattern: words[index + 1])) << 32 | Int(UInt32(bitPattern: words[index]))
}

private func layerMemorySnapshot() -> Value {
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

    func visit(_ layer: CALayer, space: CGColorSpace?) {
        layerCount += 1
        guard LoomRuntimeLimits.isSane(layer.frame), LoomRuntimeLimits.isSane(layer.bounds) else {
            invalidFrames += 1
            return
        }
        if let contents = layer.contents {
            let object = contents as AnyObject
            let bytes: Int
            let kind: String
            if CFGetTypeID(object) == CGImage.typeID {
                let image = object as! CGImage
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
        layer.sublayers?.forEach { visit($0, space: space) }
    }
    for window in NSApp.windows {
        if let layer = window.contentView?.layer { visit(layer, space: window.colorSpace?.cgColorSpace ?? currentDisplayColorSpace()) }
    }

    var mallocStats = malloc_statistics_t()
    malloc_zone_statistics(nil, &mallocStats)

    return .record([
        "invalidFrames": .int(invalidFrames), "conversionBytes": .int(convertedBytes),
        "footprint": processFootprint().map(Value.int) ?? .null,
        "mallocUsed": .int(Int(mallocStats.size_in_use)),
        "mallocAllocated": .int(Int(mallocStats.size_allocated)),
        "layerBytes": .int(totalBytes),
        "layerCount": .int(layerCount),
        "groups": .list(byOwner.map { key, entry in
            .record(["owner": .string(key.owner), "contents": .string(key.contents), "bytes": .int(entry.bytes), "count": .int(entry.count)])
        }),
    ])
}
