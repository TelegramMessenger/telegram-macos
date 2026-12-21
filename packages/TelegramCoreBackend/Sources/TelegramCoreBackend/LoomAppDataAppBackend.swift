import Foundation
import InAppSettings
import InputDataUI
import LoomAppKit; import FoundationUtils; import Colors
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LoomAppTheme: Equatable {
    public let plainBackground: Bool, dark: Bool, monochrome: Bool, name: String, accent: String, bubbles: Bool, fontSize: Double
    public let saturation: Double, tint: Int?, fontFamily: String, liquidGlassEnabled: Bool
    public init(dark: Bool, plainBackground: Bool = false, monochrome: Bool = false, name: String, accent: String, bubbles: Bool, fontSize: Double, fontFamily: String = "system", liquidGlassEnabled: Bool = false, saturation: Double = 1, tint: Int? = nil) {
        self.plainBackground = plainBackground
        (self.dark, self.monochrome, self.name, self.accent) = (dark, monochrome, name, accent)
        (self.bubbles, self.fontSize, self.saturation, self.tint) = (bubbles, fontSize, saturation, tint)
        (self.fontFamily, self.liquidGlassEnabled) = (fontFamily, liquidGlassEnabled)
    }
}

public struct LoomAppLocale: Equatable {
    public let language: String, baseLanguage: String, rtl: Bool, region: String, uses24h: Bool
    public let decimalSeparator: String, groupingSeparator: String, dates: Value
    public init(language: String, baseLanguage: String, rtl: Bool, region: String, uses24h: Bool, decimalSeparator: String = ".", groupingSeparator: String = ",", dates: Value = .null) {
        (self.language, self.baseLanguage, self.rtl, self.region) = (language, baseLanguage, rtl, region)
        (self.uses24h, self.decimalSeparator) = (uses24h, decimalSeparator)
        (self.groupingSeparator, self.dates) = (groupingSeparator, dates)
    }
}

public struct LoomAppInfo: Equatable {
    public let name: String, version: String, build: String, channel: String, liquidGlass: Bool
    public init(name: String, version: String, build: String, channel: String, liquidGlass: Bool) {
        (self.name, self.version, self.build) = (name, version, build)
        (self.channel, self.liquidGlass) = (channel, liquidGlass)
    }
}

public struct LoomAppUpdate: Equatable {
    public let status: String, error: String, downloadedBytes: Int, totalBytes: Int, version: String, text: String, critical: Bool, store: Bool
    public init(status: String, error: String = "", downloadedBytes: Int = 0, totalBytes: Int = 0, version: String = "", text: String = "", critical: Bool = false, store: Bool = false) {
        (self.critical, self.store) = (critical, store)
        (self.status, self.error, self.downloadedBytes) = (status, error, downloadedBytes)
        (self.totalBytes, self.version, self.text) = (totalBytes, version, text)
    }
}

public struct LoomAppSpeechLanguage: Equatable {
    public enum State: Equatable { case notDownloaded, downloading(Double), paused(Double), downloaded, updateAvailable }
    public let language: String, bytes: Int64, state: State, modelDownloading: Bool, downloadGivenUp: Bool, variants: [String]
    public init(language: String, bytes: Int64, state: State, modelDownloading: Bool, downloadGivenUp: Bool, variants: [String]) {
        (self.language, self.bytes, self.state, self.modelDownloading) = (language, bytes, state, modelDownloading)
        (self.downloadGivenUp, self.variants) = (downloadGivenUp, variants)
    }
}

public struct LoomAppSpeech: Equatable {
    public let available: Bool, autoDetect: Bool, enabledLanguages: [String], variants: [String: String]
    public let liveText: Bool, localTranscriptionPremium: Bool?, localTranscriptionFree: Bool?, languages: [LoomAppSpeechLanguage], hasDownloads: Bool
    public init(available: Bool, autoDetect: Bool, enabledLanguages: [String], variants: [String: String], liveText: Bool, localTranscriptionPremium: Bool?, localTranscriptionFree: Bool?, languages: [LoomAppSpeechLanguage], hasDownloads: Bool) {
        (self.available, self.autoDetect, self.enabledLanguages) = (available, autoDetect, enabledLanguages)
        (self.variants, self.liveText) = (variants, liveText)
        self.localTranscriptionPremium = localTranscriptionPremium
        (self.localTranscriptionFree, self.languages) = (localTranscriptionFree, languages)
        self.hasDownloads = hasDownloads
    }
}

public enum LoomAppSpeechCommand: Equatable {
    case refresh, select(autoDetect: Bool, languages: [String]), variant(language: String, code: String), liveText(Bool)
    case localTranscription(onDevice: Bool, isPremium: Bool), download(String), pause(String), deleteModels
}

public struct LoomCallDevices {
    public struct Device {
        let id: String, title: String, connected: Bool?, suspended: Bool?
        public init(_ id: String, _ title: String, connected: Bool? = nil, suspended: Bool? = nil) {
            (self.id, self.title, self.connected, self.suspended) = (id, title, connected, suspended)
        }
        var value: Value {
            var fields: LoomRecord = ["id": .string(id), "title": .string(title)]
            if let connected { fields["isConnected"] = .bool(connected) }
            if let suspended { fields["isSuspended"] = .bool(suspended) }
            return .record(fields)
        }
    }
    let cameras: [Device], inputs: [Device], outputs: [Device], defaultCamera: String?, defaultInput: String?
    public init(cameras: [Device], inputs: [Device], outputs: [Device], defaultCamera: String?, defaultInput: String?) {
        (self.cameras, self.inputs, self.outputs) = (cameras, inputs, outputs)
        (self.defaultCamera, self.defaultInput) = (defaultCamera, defaultInput)
    }
    func value(_ settings: VoiceCallSettings) -> Value {
        LoomAppData.callDevices(camera: cameras.map(\.value), input: inputs.map(\.value), output: outputs.map(\.value),
            defaultCamera: defaultCamera, defaultInput: defaultInput,
            selected: LoomAppData.selectedCallDevices(camera: settings.cameraInputDeviceId, input: settings.audioInputDeviceId, output: settings.audioOutputDeviceId))
    }
}

public typealias LoomAppLockdown = (enabled: Bool, categories: [(id: String, supported: [String], rule: String, defaultRule: String)])

public enum LoomAppLockdownCommand: Equatable { case enable, disable(title: String, text: String, ok: String), setRule(category: String, rule: String) }

public struct LoomAppDataAppHooks {
    public let devices: () -> Signal<LoomCallDevices, NoError>, inputLevel: (String) -> Signal<Float, NoError>, requestCallAccess: () -> Void
    public let theme: Signal<LoomAppTheme, NoError>, locale: Signal<LoomAppLocale, NoError>, info: () -> LoomAppInfo
    public let copy: (String, String, LoomCall) -> Void, liteModeChanged: () -> Void, update: Signal<LoomAppUpdate, NoError>
    public let updateAction: (LoomAppDataAction) -> Void, features: Signal<[String: Bool], NoError>, sendKeyChanged: (String) -> Void
    public typealias Proxy = (observe: (LoomCall, Signal<ProxySettings, NoError>, Bool, @escaping (Value) -> Void) -> () -> Void,
        preview: (LoomCall, LoomProxyFields, @escaping (Value) -> Void) -> () -> Void,
        resolve: (LoomCall, String) -> ProxyServerSettings?, edit: (LoomCall, ProxyServerSettings?, Bool) -> Void,
        check: (LoomCall, LoomProxyFields) -> Value?, clear: (LoomCall) -> Void, link: (LoomCall, LoomProxyFields) -> String?,
        draft: (LoomCall, LoomProxyFields) -> (original: ProxyServerSettings?, server: ProxyServerSettings)?, parse: (String) -> (ProxyServerSettings?, Bool))
    public let proxy: Proxy?
    public typealias SkinCatalog = (@escaping (Value) -> Void) -> () -> Void
    public let skins: (catalog: SkinCatalog, choose: (String) -> Void, manage: (LoomCall, String, String, String) -> Void), shortcuts: Shortcuts
    public let speech: Signal<LoomAppSpeech, NoError>, speechCommand: (LoomAppSpeechCommand) -> Void
    public let passlocked: Signal<Bool, NoError>
    public let lockdown: Signal<LoomAppLockdown, NoError>, lockdownCommand: (LoomAppLockdownCommand, LoomCall) -> Void
    public let confirmSlider: (dissolve: (LoomCall, String) -> Void, slide: (LoomCall, Double, Double, String) -> Void, interacting: (LoomCall, Bool) -> Void)
    public let passcodeMeasure: (LoomCall) -> Int
    public let modelViewer: (LoomCall, String) -> Void
    public init(theme: Signal<LoomAppTheme, NoError>, locale: Signal<LoomAppLocale, NoError>, info: @escaping () -> LoomAppInfo,
                copy: @escaping (String, String, LoomCall) -> Void, liteModeChanged: @escaping () -> Void,
                update: Signal<LoomAppUpdate, NoError> = .never(), updateAction: @escaping (LoomAppDataAction) -> Void = { _ in },
                features: Signal<[String: Bool], NoError> = .single([:]), sendKeyChanged: @escaping (String) -> Void = { _ in }, shortcuts: Shortcuts = .shared,
                proxy: Proxy? = nil, skins: (SkinCatalog, (String) -> Void, (LoomCall, String, String, String) -> Void) = ({ _ in {} }, { _ in }, { _, _, _, _ in }),
                speech: Signal<LoomAppSpeech, NoError> = .never(), speechCommand: @escaping (LoomAppSpeechCommand) -> Void = { _ in },
                devices: @escaping () -> Signal<LoomCallDevices, NoError> = { .never() },
                inputLevel: @escaping (String) -> Signal<Float, NoError> = { _ in .never() }, requestCallAccess: @escaping () -> Void = {},
                passlocked: Signal<Bool, NoError> = .single(false),
                lockdown: Signal<LoomAppLockdown, NoError> = .never(), lockdownCommand: @escaping (LoomAppLockdownCommand, LoomCall) -> Void = { _, _ in },
                confirmSlider: (dissolve: (LoomCall, String) -> Void, slide: (LoomCall, Double, Double, String) -> Void, interacting: (LoomCall, Bool) -> Void) = ({ _, _ in }, { _, _, _, _ in }, { _, _ in }),
                passcodeMeasure: @escaping (LoomCall) -> Int = { _ in 0 },
                modelViewer: @escaping (LoomCall, String) -> Void = { _, _ in }) {
        (self.devices, self.inputLevel, self.requestCallAccess) = (devices, inputLevel, requestCallAccess)
        (self.theme, self.locale, self.info, self.copy) = (theme, locale, info, copy)
        (self.liteModeChanged, self.update, self.updateAction) = (liteModeChanged, update, updateAction)
        (self.features, self.sendKeyChanged, self.shortcuts) = (features, sendKeyChanged, shortcuts)
        (self.speech, self.speechCommand) = (speech, speechCommand)
        self.passlocked = passlocked
        (self.proxy, self.skins, self.lockdown, self.lockdownCommand, self.confirmSlider, self.passcodeMeasure, self.modelViewer) = (proxy, skins, lockdown, lockdownCommand, confirmSlider, passcodeMeasure, modelViewer)
    }
}

public final class LoomAppDataAppBackend: LoomAppDataBackend {
    #if arch(arm64)
    static let arch = "arm64"
    #else
    static let arch = "x86_64"
    #endif
    public let hub = LoomAppDataHub()
    private let accountManager: AccountManager<TelegramAccountManagerTypes>, hooks: LoomAppDataAppHooks
    let settings: [String: LoomAppSetting]
    public init(accountManager: AccountManager<TelegramAccountManagerTypes>, hooks: LoomAppDataAppHooks) {
        (self.accountManager, self.hooks) = (accountManager, hooks)
        let catalog = LoomAppSettingsCatalog.make(accountManager: accountManager, liteModeChanged: hooks.liteModeChanged, sendKeyChanged: hooks.sendKeyChanged)
        self.settings = Dictionary(catalog.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }
    public func setting(_ key: String) -> LoomAppSetting? { settings[key] }
    public func present(_ native: Any, for call: LoomCall) {}
    public func startScoped(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        let read = requestRead.operation
        if read == .playbackState {
            guard case let .playbackState(key) = requestRead.fields, let slot = (call.ownerScreen?.hostObject("playback." + key) as AnyObject?) as? any LoomPlaybackSlot else { emit(.null); return {} }
            return slot.observePlayback(emit)
        }
        if let key = read.hostKey {
            return ((call.ownerScreen?.hostObject(key) as AnyObject?) as? any LoomAppDataHost)?.observe(requestRead, call: call, update: emit) ?? {}
        }
        guard let proxy = hooks.proxy else { return {} }
        if case let .proxyPreview(kind, host, port, user, password, _) = requestRead.fields { return proxy.preview(call, LoomProxyFields(kind, host, port, user, password), emit) }
        let settings = accountManager.sharedData(keys: [SharedDataKeys.proxySettings]) |> map {
            $0.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self) ?? ProxySettings.defaultSettings
        }
        return proxy.observe(call, settings, read == .proxyServers, emit)
    }
    public func start(_ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let signal: AppValueSignal
        switch requestRead.fields {
        case .skinCatalog: return hooks.skins.catalog { emit(LoomAppDataUpdate($0)) }
        case .theme:
            signal = hooks.theme |> map { t in
                LoomAppData.appTheme(plainBackground: t.plainBackground, dark: t.dark, monochrome: t.monochrome, name: t.name, accent: t.accent, bubbles: t.bubbles, fontSize: t.fontSize, fontFamily: t.fontFamily, liquidGlassEnabled: t.liquidGlassEnabled, filter: LoomAppData.themeFilter(saturation: t.saturation, tint: t.tint))
            }
        case .locale:
            signal = hooks.locale |> map { l in
                LoomAppData.appLocale(language: l.language, baseLanguage: l.baseLanguage, rtl: l.rtl, region: l.region, uses24h: l.uses24h, decimalSeparator: l.decimalSeparator, groupingSeparator: l.groupingSeparator, dates: l.dates)
            }
        case .info:
            let info = hooks.info()
            emit(LoomAppDataUpdate(LoomAppData.appInfo(name: info.name, version: info.version, build: info.build, channel: info.channel, liquidGlass: info.liquidGlass, arch: LoomAppDataAppBackend.arch)))
            return {}
        case .features: signal = hooks.features |> map { features in .record(LoomRecord(features.mapValues(Value.bool))) }
        case .callDevices: signal = combineLatest(voiceCallSettings(accountManager), hooks.devices()) |> map { $1.value($0) }
        case .callInputLevel(let id): emit(LoomAppDataUpdate(.double(0)))
            guard !id.isEmpty else { return {} }
            signal = hooks.inputLevel(id) |> distinctUntilChanged |> map { .double(Double($0)) }
        case .captureDefaults:
            func send() { emit(LoomAppDataUpdate(LoomAppData.captureDefaults(camera: FastSettings.defaultVideoShare().map { "camera:" + $0 }, screen: FastSettings.defaultScreenShare().map { "desktop:" + $0 }))) }
            let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { _ in send() }
            send()
            return { NotificationCenter.default.removeObserver(observer) }
        case .shortcuts:
            let shortcuts = hooks.shortcuts
            signal = shortcuts.changes |> deliverOnMainQueue |> map { _ in LoomAppDataAppBackend.shortcutsRecord(shortcuts.settings, shortcuts.commands) }
        case .speech: signal = hooks.speech |> map(Self.speechRecord)
        case .passlocked: signal = hooks.passlocked |> distinctUntilChanged |> map(Value.bool)
        case .lockdown: signal = hooks.lockdown |> map(Self.lockdownRecord)
        case .update:
            signal = hooks.update |> distinctUntilChanged |> map { u in
                LoomAppData.appUpdate(critical: u.critical, store: u.store, status: u.status, error: u.error, downloadedBytes: u.downloadedBytes, totalBytes: u.totalBytes, version: u.version, text: u.text)
            }
        default: emit(.emptyUpdate)
            return {}
        }
        return (signal |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }
    public func perform(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case let .checkProxy(inputEvent, kind, host, port, user, password): if let result = hooks.proxy?.check(call, LoomProxyFields(kind, host, port, user, password)) { call.send(inputEvent, [result]) }
        case .clearProxySecrets: hooks.proxy?.clear(call)
        case let .copyProxyLink(kind, host, port, user, password): if let link = hooks.proxy?.link(call, LoomProxyFields(kind, host, port, user, password)), !link.isEmpty { hooks.copy(link, "", call) }
        case .importProxyClipboard:
            guard let proxy = hooks.proxy, (call.ownerScreen?.hostObject("proxy.connections") as AnyObject?) != nil else { return }
            guard let text = Platform.current.pasteboard.string(forType: .string), text.utf8.count <= 8192,
                  let link = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  link.user == nil, link.password == nil, link.port == nil, link.fragment == nil,
                  let host = link.host?.lowercased(), let query = link.percentEncodedQuery else { call.send("proxyImportFailed", []); return }
            let telegram = link.scheme?.lowercased() == "tg" && link.path.isEmpty
            let shortLink = link.scheme?.lowercased() == "https" && host == "t.me" && link.path.hasPrefix("/")
            let kind = telegram ? host : shortLink ? String(link.path.dropFirst()) : ""
            guard ["socks", "proxy", "webproxy"].contains(kind), let server = proxy.parse("tg://"+kind+"?"+query).0,
                  !server.host.isEmpty, (1...65535).contains(server.port) else { call.send("proxyImportFailed", []); return }
            proxy.edit(call, server, true)
        case .editProxy(let inputId):
            let id = inputId, server = hooks.proxy?.resolve(call, id)
            if id.isEmpty || server != nil { hooks.proxy?.edit(call, server, false) }
        case .enableProxy, .disableProxy, .proxyForCalls, .connectProxy, .removeProxy, .saveProxy:
            let selected: ProxyServerSettings? = switch requestAction.fields {
            case .connectProxy(let key), .removeProxy(let key): hooks.proxy?.resolve(call, key)
            default: nil
            }
            let draft: (original: ProxyServerSettings?, server: ProxyServerSettings)? = if case let .saveProxy(kind, host, port, user, password) = requestAction.fields {
                hooks.proxy?.draft(call, LoomProxyFields(kind, host, port, user, password))
            } else { nil }
            let request = updateProxySettingsInteractively(accountManager: accountManager) { current in
                var servers = current.servers, active = current.activeServer, enabled = current.enabled, calls = current.useForCalls
                switch requestAction.fields {
                case .enableProxy:
                    guard let first = active ?? servers.first else { return current }
                    (active, enabled) = (first, true)
                case .disableProxy: enabled = false
                case .proxyForCalls(let flag): calls = flag
                case .connectProxy:
                    guard let selected else { return current }
                    (active, enabled) = (selected, true)
                case .removeProxy:
                    guard let selected else { return current }
                    if let index = servers.firstIndex(of: selected) { servers.remove(at: index) }
                    if active == selected { active = nil; enabled = false }
                case .saveProxy:
                    guard let draft else { return current }
                    if let original = draft.original {
                        if let index = servers.firstIndex(of: original) { servers[index] = draft.server } else { servers.append(draft.server) }
                        if active == original { active = draft.server }
                    } else {
                        if !servers.contains(draft.server) { servers.append(draft.server) }
                        (active, enabled) = (draft.server, true)
                    }
                default: return current
                }
                return ProxySettings(enabled: enabled, servers: servers, activeServer: active, useForCalls: calls)
            }
            _ = (request |> deliverOnMainQueue).startStandalone(next: { _ in if draft != nil { call.send("saved", []) } })
        case .chooseSkin(let inputId): hooks.skins.choose(inputId)
        case .importSkin: hooks.skins.manage(call, "import", "", "")
        case .manageSkin(let inputAction, let inputId, let inputName): hooks.skins.manage(call, inputAction, inputId, inputName)
        case .activateApp: Platform.current.application.activate(ignoringOtherApps: true)
        case .replayMedia(let inputId): ((call.ownerScreen?.hostObject("playback." + inputId) as AnyObject?) as? any LoomPlaybackSlot)?.replay()
        case .openModel, .showModelInFinder, .saveModelAs: hooks.modelViewer(call, requestAction.operation.rawValue)
        case .copy(let text, let inputToast):
            hooks.copy(text, (inputToast ?? ""), call)
        case .checkUpdate, .downloadUpdate, .installUpdate, .installUpdateWithNotes: hooks.updateAction(requestAction.operation)
        case .refreshSpeech: hooks.speechCommand(.refresh)
        case .setSpeechSelection(let inputAutoDetect, let inputLanguages): hooks.speechCommand(.select(autoDetect: inputAutoDetect, languages: inputLanguages))
        case .setSpeechVariant(let inputLanguage, let inputCode): hooks.speechCommand(.variant(language: inputLanguage, code: inputCode))
        case .setSpeechLiveText(let inputOn): hooks.speechCommand(.liveText(inputOn))
        case .setSpeechLocalTranscription(let inputOnDevice, let inputIsPremium): hooks.speechCommand(.localTranscription(onDevice: inputOnDevice, isPremium: inputIsPremium))
        case .downloadSpeechModel(let inputLanguage): hooks.speechCommand(.download(inputLanguage))
        case .pauseSpeechModel(let inputLanguage): hooks.speechCommand(.pause(inputLanguage))
        case .deleteSpeechModels: hooks.speechCommand(.deleteModels)
        case .requestCallAccess: hooks.requestCallAccess()
        case .setCallDevice(let inputKind, let inputId):
            let id = inputId.isEmpty ? nil : inputId
            _ = updateVoiceCallSettingsSettingsInteractively(accountManager: accountManager) { settings in
                switch inputKind {
                case "camera": settings.withUpdatedCameraInputDeviceId(id)
                case "input": settings.withUpdatedAudioInputDeviceId(id)
                case "output": settings.withUpdatedAudioOutputDeviceId(id)
                default: settings
                }
            }.startStandalone()
        case .setCaptureSource(let id):
            if id.hasPrefix("camera:") { FastSettings.setDefaultVideoShare(String(id.dropFirst("camera:".count))) } else if id.hasPrefix("desktop:") { FastSettings.setDefaultScreenShare(String(id.dropFirst("desktop:".count))) }
        case .setCaptureMicrophone(let inputOn): FastSettings.updateVCShareMicro(inputOn)
        case _ where requestAction.operation.hostKey != nil:
            ((call.ownerScreen?.hostObject(requestAction.operation.hostKey!) as AnyObject?) as? any LoomAppDataHost)?.perform(requestAction, call: call)
        case .enableLockdown: hooks.lockdownCommand(.enable, call)
        case .disableLockdown(let inputTitle, let inputText, let inputOk): hooks.lockdownCommand(.disable(title: inputTitle, text: inputText, ok: inputOk), call)
        case .setLockdownRule(let inputCategory, let inputRule): hooks.lockdownCommand(.setRule(category: inputCategory, rule: inputRule), call)
        case .confirmDissolve(let inputEvent): hooks.confirmSlider.dissolve(call, inputEvent)
        case .confirmSlide(let inputTarget, let inputDuration, let inputEvent): hooks.confirmSlider.slide(call, inputTarget, inputDuration, inputEvent)
        case .confirmInteracting(let inputActive): hooks.confirmSlider.interacting(call, inputActive)
        case .measurePasscode: call.send("measured", [.int(hooks.passcodeMeasure(call))])
        case .setShortcuts(let inputOverrides, let inputCustom):
            func entries(_ value: Value, _ id: String) -> [String: String] {
                var out: [String: String] = [:]
                for case let .record(record) in value.asList ?? [] { if let name = record[id]?.asString, let key = record["key"]?.asString { out[name] = key } }
                return out
            }
            hooks.shortcuts.replaceSettings(ShortcutSettings(overrides: entries(Value.list(inputOverrides), "id"), custom: entries(Value.list(inputCustom), "command")))
        case .clipboardURL(let inputEvent):
            let link = Self.urlFromPasteboard()
            call.send(inputEvent, [link.map(Value.string) ?? .null])
        default: return
        }
    }
}

extension LoomAppDataAppBackend {
    private static let pasteboardURLDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func urlFromPasteboard() -> String? {
        guard let value = Platform.current.pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        let range = NSRange(value.startIndex..., in: value)
        guard pasteboardURLDetector?.firstMatch(in: value, options: [], range: range)?.range == range else { return nil }
        return value
    }

    static func lockdownRecord(_ lockdown: LoomAppLockdown) -> Value {
        LoomAppData.appLockdown(enabled: lockdown.enabled, rules: lockdown.categories.map {
            LoomAppData.lockdownRule(id: $0.id, supported: $0.supported, rule: $0.rule, defaultRule: $0.defaultRule)
        })
    }
    static func speechRecord(_ speech: LoomAppSpeech) -> Value {
        func language(_ s: LoomAppSpeechLanguage) -> Value {
            let (state, progress): (String, Double) = switch s.state {
            case .notDownloaded: ("notDownloaded", 0)
            case let .downloading(value): ("downloading", value)
            case let .paused(value): ("paused", value)
            case .downloaded: ("downloaded", 1)
            case .updateAvailable: ("updateAvailable", 0)
            }
            return LoomAppData.speechLanguage(language: s.language, bytes: s.bytes, state: state, progress: progress, modelDownloading: s.modelDownloading, downloadGivenUp: s.downloadGivenUp, variants: s.variants)
        }
        return LoomAppData.appSpeech(ready: true, available: speech.available, autoDetect: speech.autoDetect, enabledLanguages: speech.enabledLanguages,
            picked: LoomRecord(speech.variants.mapValues(Value.string)), liveText: speech.liveText, localTranscriptionPremium: speech.localTranscriptionPremium,
            localTranscriptionFree: speech.localTranscriptionFree, hasDownloads: speech.hasDownloads, languages: speech.languages.map(language))
    }
    static func shortcutsRecord(_ settings: ShortcutSettings, _ commands: [ShortcutCommand]) -> Value {
        func list(_ map: [String: String], id: String) -> Value { .list(map.sorted { $0.key < $1.key }.map { .record([id: .string($0.key), "key": .string($0.value)]) }) }
        return LoomAppData.appShortcuts(overrides: list(settings.overrides, id: "id"), custom: list(settings.custom, id: "command"),
            commands: commands.map { LoomAppData.shortcutCommand(id: $0.id, title: $0.title, section: $0.section, scope: $0.scope) })
    }
}

enum LoomAppSettingsCatalog {
    static let liteKeys = LiteMode.allKeys.map(\.rawValue), sendKeys: [(String, SendingType)] = [("enter", .enter), ("cmd_enter", .cmdEnter)]
    static let forceTouch: [(String, ForceTouchAction)] = [("react", .react), ("reply", .reply), ("edit", .edit), ("forward", .forward), ("preview_media", .previewMedia)]
    static func make(accountManager: AccountManager<TelegramAccountManagerTypes>, liteModeChanged: @escaping () -> Void, sendKeyChanged: @escaping (String) -> Void = { _ in }) -> [LoomAppSetting] {
        func observing(_ signal: Signal<Value, NoError>) -> (@escaping (Value) -> Void) -> () -> Void {
            { emit in (signal |> distinctUntilChanged |> deliverOnMainQueue).start(next: emit).dispose } }
        func flag(_ key: String, _ read: @escaping (BaseApplicationSettings) -> Bool, _ write: @escaping (BaseApplicationSettings, Bool) -> BaseApplicationSettings) -> LoomAppSetting {
            LoomAppSetting(key, .bool, observe: observing(baseAppSettings(accountManager: accountManager) |> map { .bool(read($0)) }), write: { value in
                _ = updateBaseAppSettingsInteractively(accountManager: accountManager) { write($0, value.isTruthy) }.startStandalone()
            })
        }
        func lite(_ key: String, _ kind: LoomAppSetting.Kind, read: @escaping (LiteMode) -> Value, write: @escaping (inout LiteMode, Value) -> Void) -> LoomAppSetting {
            LoomAppSetting(key, kind, observe: observing(baseAppSettings(accountManager: accountManager) |> map { read($0.liteMode) }), write: { value in
                _ = updateBaseAppSettingsInteractively(accountManager: accountManager) { settings in
                    settings.updateLiteMode { mode in
                        var mode = mode
                        write(&mode, value)
                        return mode
                    }
                }.startStandalone(completed: liteModeChanged)
            })
        }
        func stored(_ key: String, _ kind: LoomAppSetting.Kind, read: @escaping () -> Value, write: @escaping (Value) -> Void) -> LoomAppSetting {
            LoomAppSetting(key, kind, observe: { emit in
                emit(read())
                let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { _ in emit(read()) }
                return { NotificationCenter.default.removeObserver(observer) }
            }, write: write)
        }
        func fast(_ key: String, _ read: @escaping () -> Bool, _ write: @escaping (Bool) -> Void) -> LoomAppSetting {
            stored(key, .bool, read: { .bool(read()) }, write: { write($0.isTruthy) })
        }
        func spelling(_ key: String, _ defaultsKey: String) -> LoomAppSetting {
            let name = defaultsKey + "TGGrowingTextView"
            return fast(key, { UserDefaults.standard.bool(forKey: name) }, { UserDefaults.standard.set($0, forKey: name) })
        }
        return [lite("power.saving", .bool, read: { .bool($0.enabled) }, write: { $0.enabled = $1.isTruthy }),
            lite("power.low_battery", .int(10...100, step: 10), read: { .integer($0.lowBatteryPercent) }, write: { mode, value in
                if let percent = value.asInt { mode.lowBatteryPercent = Int32(percent) }
            }), lite("power.liquid_glass", .bool, read: { .bool($0.liquidGlassEnabled) }, write: { $0.liquidGlassEnabled = $1.isTruthy }),
            lite("power.keys", .subset(liteKeys), read: { mode in .list(liteKeys.filter { key in mode.keys.contains(where: { $0.rawValue == key }) }.map(Value.string)) }, write: { mode, value in
                guard case let .list(items) = value else { return }
                mode.keys = items.compactMap { LiteModeKey(rawValue: $0.text) }
            }), flag("emoji.suggest", { $0.predictEmoji }, { $0.withUpdatedPredictEmoji($1) }), flag("emoji.large", { $0.bigEmoji }, { $0.withUpdatedBigEmoji($1) }),
            flag("media.high_quality_stories", { $0.highQualityStories }, { $0.withUpdatedStoriesQuaility($1) }),
            flag("app.calls_tab", { $0.showCallsTab }, { $0.withUpdatedShowCallsTab($1) }),
            flag("app.contacts_tab", { $0.showContactsTab }, { $0.withUpdatedShowContactsTab($1) }),
            flag("app.menu_bar_icon", { $0.statusBar }, { $0.withUpdatedStatusBar($1) }), flag("app.sidebar", { $0.sidebar }, { $0.withUpdatedSidebar($1) }),
            flag("app.translate_bar", { $0.translateChats }, { $0.withUpdatedTranslateChannels($1) }),
            LoomAppSetting("app.preview_chats", .bool, observe: observing(additionalSettings(accountManager: accountManager) |> map { .bool($0.previewChats) }), write: { value in
                _ = updateAdditionalSettingsInteractively(accountManager: accountManager) { $0.withUpdatedPreviewChats(value.isTruthy) }.startStandalone()
            }),
            LoomAppSetting("app.interface_scale", .choice(FastSettings.interfaceScales.map(String.init)), observe: observing(FastSettings.interfaceScaleSignal |> map { .string(String($0)) }),
                           write: { if let percent = Int($0.text) { FastSettings.interfaceScale = percent } }),
            fast("app.copy_formatting", { FastSettings.enableRTF }, { FastSettings.enableRTF = $0 }),
            fast("app.empty_tips", { FastSettings.emptyTips }, FastSettings.updateEmptyTips),
            stored("app.folder_tabs", .choice(["default", "text", "both", "icons"]), read: { .string(UserDefaults.standard.string(forKey: "folderTabsAppearance") ?? "default") }, write: { UserDefaults.standard.set($0.text, forKey: "folderTabsAppearance") }),
            fast("app.show_ids", { FastSettings.canViewPeerId }, { FastSettings.canViewPeerId = $0 }),
            fast("app.in_app_sounds", { FastSettings.inAppSounds }, { FastSettings.toggleInAppSouds($0) }),
            fast("emoji.replace", { FastSettings.isPossibleReplaceEmojies }, { FastSettings.toggleAutomaticReplaceEmojies($0) }),
            fast("emoji.suggest_custom", { FastSettings.suggestSwapEmoji }, { FastSettings.toggleSwapEmoji($0) }),
            fast("input.channel_hashtag_used", { FastSettings.hasHashtagChannelBadge }, { FastSettings.hasHashtagChannelBadge = $0 }),
            fast("media.group_attachments", { FastSettings.isNeedCollage }, { FastSettings.isNeedCollage = $0 }),
            fast("media.send_large_photos", { FastSettings.sendLargePhotos }, { FastSettings.sendLargePhotos($0) }),
            spelling("input.spell_check", "ContinuousSpellCheckingEnabled"), spelling("input.grammar_check", "GrammarCheckingEnabled"),
            spelling("input.auto_correct", "AutomaticSpellingCorrectionEnabled"), stored("input.send_with", .choice(sendKeys.map(\.0)), read: {
                .string(sendKeys.first(where: { $0.1 == FastSettings.sendingType })?.0 ?? "enter")
            }, write: { value in
                let type = sendKeys.first(where: { $0.0 == value.text })?.1 ?? .enter
                if FastSettings.sendingType != type { sendKeyChanged(value.text) }
                FastSettings.changeSendingType(type)
            }), stored("app.force_touch", .choice(forceTouch.map(\.0)), read: {
                .string(forceTouch.first(where: { $0.1 == FastSettings.forceTouchAction })?.0 ?? "react")
            }, write: { value in FastSettings.toggleForceTouchAction(forceTouch.first(where: { $0.0 == value.text })?.1 ?? .react) })]
    }
}
