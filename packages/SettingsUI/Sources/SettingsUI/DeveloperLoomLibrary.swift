import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import ApiCredentials
import MtProtoKit
import Postbox
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import ColorPalette
import FoundationUtils
import AccountResetSupport
import AlertsUI
import InAppSettings
import LoomCore
import LoomTelegram

private final class DeveloperLoomStore {
    var remoteVideo = UserDefaults.standard.object(forKey: "CallsRemoteSoftwareVideo") as? Bool ?? true
    var remoteAudio = UserDefaults.standard.object(forKey: "CallsRemoteOpusAudio") as? Bool ?? true
    var compactMemory = UserDefaults.standard.object(forKey: "CompactMemoryAllocator") as? Bool ?? true
    var engine: NetworkEngineKind = .mtProtoKit
    let changes = ValuePromise(0, ignoreRepeated: true)
    let resetDisposable = MetaDisposable()
    private var revision = 0

    func changed() {
        revision += 1
        changes.set(revision)
    }

    deinit {
        resetDisposable.dispose()
    }
}

private var developerIsDebugBuild: Bool {
    #if DEBUG
    return true
    #else
    return false
    #endif
}

public enum DeveloperLoomUpdates {
    public static var status: (() -> (flavour: String, appBuild: String, revision: Int64, screenCount: Int, rejected: [String: String]))?
}

public enum DeveloperLoomTools {
    public static var showsDeveloper = false
    public static var showsInGeneralSettings = false
    public static var openMockups: (() -> Void)?
    public static var resetOverrides: (() -> Void)?
    public static var resetPermissions: (() -> Void)?
    public static var inspector: (() -> (enabled: Bool, input: Bool))?
    public static var setInspector: ((_ enabled: Bool, _ input: Bool) -> Void)?
}

enum DeveloperLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let store = DeveloperLoomStore()

        libraries.implementSource("developer.settings") { _, _, update in
            let disposable = combineLatest(queue: .mainQueue(),
                context.sharedContext.accountManager.sharedData(keys: [SharedDataKeys.loggingSettings, SharedDataKeys.networkEngineSettings]),
                context.engine.developerNetworkSettings(),
                store.changes.get()
            ).start(next: { sharedData, networkSettings, _ in
                let logging = sharedData.entries[SharedDataKeys.loggingSettings]?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings
                let networkEngine = sharedData.entries[SharedDataKeys.networkEngineSettings]?.get(NetworkEngineSettings.self) ?? NetworkEngineSettings.defaultSettings
                store.engine = networkEngine.engine
                let inspector = DeveloperLoomTools.inspector?()
                let updates = DeveloperLoomUpdates.status?()
                update(.record([
                    "ready": .bool(true),
                    "logs": .bool(logging.logToFile),
                    "animateInputEmoji": .bool(FastSettings.animateInputEmoji),
                    "nativeGraphicContext": .bool(FastSettings.useNativeGraphicContext),
                    "remoteVideo": .bool(store.remoteVideo),
                    "remoteAudio": .bool(store.remoteAudio),
                    "compactMemory": .bool(store.compactMemory),
                    "debugWebApp": .bool(FastSettings.debugWebApp),
                    "network": networkSettings.useNetworkFramework.map(Value.bool) ?? .null,
                    "engine": .string(networkEngine.engine.rawValue),
                    "activeEngine": .string(context.account.network.engineKind.rawValue),
                    "downloads": networkSettings.useExperimentalDownload.map(Value.bool) ?? .null,
                    "showPeerId": .bool(FastSettings.canViewPeerId),
                    "newsSkipReadHistory": .bool(FastSettings.newsSkipReadHistory),
                    "accessibilityTree": .bool(FastSettings.accessibilityTreeEnabled),
                    "newsFeed": .bool(newsFeedApiIsAvailable),
                    "debug": .bool(developerIsDebugBuild),
                    "loomTools": .bool(DeveloperLoomTools.showsDeveloper),
                    "loomMockups": .bool(DeveloperLoomTools.openMockups != nil),
                    "loomOverrides": .bool(DeveloperLoomTools.resetOverrides != nil),
                    "loomPermissions": .bool(DeveloperLoomTools.resetPermissions != nil),
                    "inspector": inspector.map { Value.record(["enabled": .bool($0.enabled), "input": .bool($0.input)]) } ?? .null,
                    "loomUpdates": updates.map { status in
                        Value.record([
                            "flavour": .string(status.flavour),
                            "appBuild": .string(status.appBuild),
                            "revision": .int(Int(status.revision)),
                            "screenCount": .int(status.screenCount),
                            "rejected": .record(status.rejected.mapValues(Value.string)),
                        ])
                    } ?? .null,
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("developer.set") { args, _ in
            guard args.count == 2 else {
                return
            }
            let on = args[1].isTruthy
            switch args[0].text {
            case "logs":
                MTLogSetEnabled(on)
                _ = updateLoggingSettings(accountManager: context.sharedContext.accountManager, {
                    $0.withUpdatedLogToFile(on)
                }).start()
                Logger.shared.logToConsole = false
                Logger.shared.logToFile = on
            case "animateInputEmoji":
                if FastSettings.animateInputEmoji != on {
                    FastSettings.toggleAnimateInputEmoji()
                }
            case "nativeGraphicContext":
                if FastSettings.useNativeGraphicContext != on {
                    FastSettings.toggleNativeGraphicContext()
                    AppActions.perform(.developerUpdateGraphicContext, context)
                }
            case "remoteVideo":
                store.remoteVideo = on
                UserDefaults.standard.set(on, forKey: "CallsRemoteSoftwareVideo")
            case "remoteAudio":
                store.remoteAudio = on
                UserDefaults.standard.set(on, forKey: "CallsRemoteOpusAudio")
            case "compactMemory":
                store.compactMemory = on
                UserDefaults.standard.set(on, forKey: "CompactMemoryAllocator")
            case "debugWebApp":
                if FastSettings.debugWebApp != on {
                    FastSettings.toggleDebugWebApp()
                }
            case "network":
                _ = context.engine.updateDeveloperNetworkSettings { current in
                    var current = current
                    current.useNetworkFramework = on
                    return current
                }.start()
            case "downloads":
                _ = context.engine.updateDeveloperNetworkSettings { current in
                    var current = current
                    current.useExperimentalDownload = on
                    return current
                }.start()
            case "showPeerId":
                FastSettings.canViewPeerId = on
            case "newsSkipReadHistory":
                FastSettings.newsSkipReadHistory = on
            case "inspector", "inspectorInput":
                guard developerIsDebugBuild, let current = DeveloperLoomTools.inspector?() else { return }
                let enabled = args[0].text == "inspector" ? on : current.enabled
                let input = args[0].text == "inspectorInput" ? on : current.input
                DeveloperLoomTools.setInspector?(enabled, input)
            case "accessibilityTree":
                FastSettings.accessibilityTreeEnabled = on
                TGUIKitAccessibility.isEnabled = FastSettings.accessibilityTreeEffective
            default:
                return
            }
            store.changed()
        }

        libraries.implementAction("developer.setEngine") { args, _ in
            let engine: NetworkEngineKind = args.first?.text == "rust" ? .rust : .mtProtoKit
            if store.engine == engine {
                return
            }
            _ = updateNetworkEngineSettings(accountManager: context.sharedContext.accountManager, { current in
                var current = current
                current.engine = engine
                return current
            }).start()
            let network = context.account.network
            if engine != network.engineKind {
                if network.switchEngine(to: engine, reason: "developer settings") {
                    store.changed()
                } else if network.isRustEngineDisabled {
                    alert(for: context.window, header: "Network Engine", info: "The server disabled the Rust engine (mtproto_engine_rust_disabled).")
                } else {
                    verifyAlert(for: context.window, header: "Network Engine", information: "Restart Telegram to switch the network engine.", ok: L.common.restart, successHandler: { _ in
                        restartApp()
                    })
                }
            }
        }

        libraries.implementAction("developer.addAccount") { _, _ in
            verifyAlert(for: context.window, header: "Add Account", information: nil, ok: "Add", option: "Test Environment", optionIsSelected: false, successHandler: { result in
                context.sharedContext.beginNewAuth(testingEnvironment: result == .thrid)
            })
        }

        libraries.implementAction("developer.openLogs") { _, _ in
            NSWorkspace.shared.activateFileViewerSelecting([ApiEnvironment.containerURL!.appendingPathComponent("logs")])
        }

        libraries.implementAction("developer.memoryReport") { _, _ in
            let report = layerMemoryReport()
            Logger.shared.log("Memory", report)
            alert(for: context.window, header: "Memory Report", info: report.split(separator: "\n").prefix(18).joined(separator: "\n"))
        }

        libraries.implementAction("developer.accessibilityAudit") { _, _ in
            let windows = NSApp.windows.filter { $0.isVisible }
            var lines: [String] = []
            for window in windows {
                for issue in AccessibilityAudit.audit(window) {
                    lines.append("[\(window.title.isEmpty ? String(describing: type(of: window)) : window.title)] \(issue)")
                }
            }
            let report = lines.isEmpty ? "No accessibility issues in \(windows.count) window(s)." : lines.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            Logger.shared.log("Accessibility", report)
            alert(for: context.window, header: "Accessibility Audit", info: lines.isEmpty ? report : "\(lines.count) issue(s), copied to the clipboard.\n\n" + lines.prefix(12).joined(separator: "\n"))
        }

        libraries.implementAction("developer.plugins") { _, _ in
            SettingsPluginHooks.open?(context)
        }

        libraries.implementAction("developer.mockups") { _, _ in
            DeveloperLoomTools.openMockups?()
        }
        libraries.implementAction("developer.loomDeveloper") { _, _ in
            LoomDeveloperWindow.open(context: context)
        }

        libraries.implementAction("developer.resetLoomOverrides") { _, _ in
            DeveloperLoomTools.resetOverrides?()
        }

        libraries.implementAction("developer.resetLoomPermissions") { _, _ in
            DeveloperLoomTools.resetPermissions?()
        }

        libraries.implementAction("developer.crash") { _, _ in
            var array: [Int] = []
            array[1] = 0
        }

        libraries.implementAction("developer.reset") { args, _ in
            let action: DeveloperAppReset = args.first?.text == "databaseAndCache" ? .databaseAndCache : .database
            confirmDeveloperAppReset(for: context.window, action: action) {
                guard let parameters = context.sharedContext.appEncryptionValue.decrypt(), let key = ValueBoxEncryptionParameters.Key(data: parameters.key), let salt = ValueBoxEncryptionParameters.Salt(data: parameters.salt) else {
                    alert(for: context.window, header: L.developer.viewControllerResetApp, info: L.developer.viewControllerResetAppLoginNotPreserved)
                    return
                }
                var previous: ValueBoxEncryptionParameters.Previous?
                if let previousKey = parameters.previousKey.flatMap(ValueBoxEncryptionParameters.Key.init(data:)), let previousSalt = parameters.previousSalt.flatMap(ValueBoxEncryptionParameters.Salt.init(data:)) {
                    previous = ValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt)
                }
                let backupStore = DeveloperAppResetBackupStore(accountBasePath: context.account.basePath, accountId: context.account.id, encryptionParameters: ValueBoxEncryptionParameters(forceEncryptionIfNoSet: true, key: key, salt: salt, previous: previous))
                store.resetDisposable.set((context.engine.developerAccountBackupData()
                |> mapToSignal { backupData in
                    return saveDeveloperAppResetBackup(backupData, store: backupStore, accountManager: context.sharedContext.accountManager)
                }
                |> deliverOnMainQueue).start(next: { saved in
                    guard saved else {
                        alert(for: context.window, header: "Reset App", info: "Could not preserve your login. The database has not been cleared.")
                        return
                    }
                    do {
                        try action.performAndRelaunch(accountBasePath: context.account.basePath, backupStore: backupStore, process: appRelaunchProcess())
                    } catch {
                        alert(for: context.window, header: "Reset App", info: "Could not prepare to restart Telegram. Please try again.")
                    }
                }))
            }
        }

        return libraries
    }
}

private extension TelegramEngine {
    func developerNetworkSettings() -> Signal<NetworkSettings, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.networkSettings]) |> map { view in
            view.values[PreferencesKeys.networkSettings]?.get(NetworkSettings.self) ?? .defaultSettings
        }
    }

    func updateDeveloperNetworkSettings(_ update: @escaping (NetworkSettings) -> NetworkSettings) -> Signal<Void, NoError> {
        updateNetworkSettingsInteractively(postbox: account.postbox, network: account.network, update)
    }

    func developerAccountBackupData() -> Signal<AccountBackupData?, NoError> {
        accountBackupData(postbox: account.postbox)
    }
}

func confirmDeveloperAppReset(for window: Window, action: DeveloperAppReset, reset: @escaping () -> Void) {
    let presentation = theme.withUpdatedColors(theme.colors.withAccentColor(.init(theme.colors.redUI)))
    verifyAlert(for: window, header: action.title, information: "All secret chats will be lost.", ok: DeveloperAppReset.database.title, successHandler: { _ in
        reset()
    }, presentation: presentation)
}


private func layerMemoryReport() -> String {
    struct Entry {
        var count: Int = 0
        var bytes: Int = 0
    }
    var byOwner: [String: Entry] = [:]
    var layerCount = 0
    var totalBytes = 0

    func visit(_ layer: CALayer) {
        layerCount += 1
        if let contents = layer.contents {
            let object = contents as AnyObject
            let bytes: Int
            let kind: String
            if CFGetTypeID(object) == CGImage.typeID {
                let image = object as! CGImage
                bytes = image.bytesPerRow * image.height
                kind = "image"
            } else {
                let scale = layer.contentsScale
                bytes = Int(layer.bounds.width * scale) * Int(layer.bounds.height * scale) * 4
                kind = String(describing: type(of: object))
            }
            if bytes > 0 {
                let owner = (layer.delegate as? NSView).map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
                let key = "\(owner) <\(kind)>"
                var entry = byOwner[key] ?? Entry()
                entry.count += 1
                entry.bytes += bytes
                byOwner[key] = entry
                totalBytes += bytes
            }
        }
        for sublayer in layer.sublayers ?? [] {
            visit(sublayer)
        }
    }
    for window in NSApp.windows {
        if let layer = window.contentView?.layer {
            visit(layer)
        }
    }

    var lines: [String] = []
    var vmInfo = task_vm_info_data_t()
    var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let vmResult = withUnsafeMutablePointer(to: &vmInfo) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
        }
    }
    if vmResult == KERN_SUCCESS {
        lines.append(String(format: "footprint %.1f MB", Double(vmInfo.phys_footprint) / 1048576))
    }
    var mallocStats = malloc_statistics_t()
    malloc_zone_statistics(nil, &mallocStats)
    lines.append(String(format: "malloc in use %.1f MB, allocated %.1f MB", Double(mallocStats.size_in_use) / 1048576, Double(mallocStats.size_allocated) / 1048576))
    lines.append(String(format: "layer contents %.1f MB in %d layers", Double(totalBytes) / 1048576, layerCount))
    for (key, entry) in byOwner.sorted(by: { $0.value.bytes > $1.value.bytes }).prefix(40) {
        lines.append(String(format: "%7.2f MB x%-4d %@", Double(entry.bytes) / 1048576, entry.count, key))
    }
    #if DEBUG
    lines.append(ContentsColorSpaceAudit.report())
    #endif
    return lines.joined(separator: "\n")
}
