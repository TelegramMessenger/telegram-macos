import DocumentXPC
import Foundation
import InAppSettings
import LocalAgent
import LoomApp
import LoomTelegramAPI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum LoomAppDataAIAssistant {
    public static func appendShortcut(_ script: String, _ step: String) -> Value {
        .string(AIShortcutEditing.append(step, to: script))
    }

    public static func errorValue(_ error: LocalAgentError) -> Value {
        switch error {
        case .unavailable: return .record(["kind": .string("unavailable")])
        case .stopped: return .record(["kind": .string("stopped")])
        case let .transport(m): return .record(["kind": .string("transport"), "message": .string(m)])
        case let .agent(m): return .record(["kind": .string("agent"), "message": .string(m)])
        }
    }

    static func taskReply(revision: Value, detail: LocalAgentTaskDetail?, error: LocalAgentError? = nil, now: Int) -> Value {
        let ts: (Date) -> Value = { .int(Int($0.timeIntervalSince1970)) }
        let taskVal: (LocalAgentTask) -> Value = { .record(["id": .int($0.id), "title": .string($0.title), "status": .string($0.status.rawValue), "seconds": .int($0.seconds), "chat": .string($0.chat), "result": $0.result.map(Value.string) ?? .null]) }
        return .record([
            "revision": revision,
            "detail": detail.map { d in .record(["task": taskVal(d.task), "prompt": .string(d.prompt), "started": ts(d.started), "ended": d.ended.map(ts) ?? .null, "now": .int(now), "attempts": .int(d.attempts), "transcript": .list(d.transcript.map { .record(["kind": .string($0.kind.rawValue), "emoji": .string($0.emoji), "title": .string($0.title), "text": .string($0.text), "started": ts($0.started), "ended": $0.ended.map(ts) ?? .null, "seconds": $0.seconds.map(Value.int) ?? .null]) })]) } ?? .null,
            "error": error.map(errorValue) ?? .null,
        ])
    }

    static func literalMarkdown(_ text: String) -> Value { markdownValue(String(decoding: text.utf16.prefix(DocumentTextPolicy.maximumTextUnits), as: UTF16.self)) }
    static func parseMarkdown(_ text: String, completion: @escaping (Value?) -> Void) -> DocumentCancellation? {
        guard !text.isEmpty, text.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        return DocumentClient.fast.importInlineMarkdown(data: Data(text.utf8)) { completion($0.map { markdownValue(AIAssistantMarkdown.filteredDisplay($0)) }) }
    }
    private static func markdownValue(_ text: String, spans: Value = .null) -> Value { .record(["text": .string(text), "spans": spans]) }
    private static func markdownValue(_ markdown: DocumentInlineMarkdown) -> Value {
        guard !markdown.entities.isEmpty else { return markdownValue(markdown.text) }
        let text = markdown.text as NSString; var spans: [Value] = [], offset = 0
        for entity in markdown.entities {
            let start = entity.range.lowerBound
            if start > offset { spans.append(.string(text.substring(with: NSRange(location: offset, length: start - offset)))) }
            var span: [String: Value] = ["text": .string(text.substring(with: NSRange(location: start, length: entity.range.count)))]
            switch entity.type {
            case .Bold: span["weight"] = .string("bold"); case .Italic: span["italic"] = .bool(true)
            case .Code, .Pre: span["mono"] = .bool(true); case .Strikethrough: span["strike"] = .bool(true)
            case let .TextUrl(url): span["link"] = .string(url); case .Spoiler, .BlockQuote: break
            }
            spans.append(.record(span)); offset = entity.range.upperBound
            if spans.count > LoomSpans.maxSpans { return markdownValue(markdown.text) }
        }
        if offset < text.length { spans.append(.string(text.substring(from: offset))) }
        return markdownValue(markdown.text, spans: spans.count <= LoomSpans.maxSpans ? .list(spans) : .null)
    }

    public static var settingsStatus: Signal<Value?, NoError> {
        guard DictatorInstaller.runsOnThisMac else { return .single(nil) }
        let service = AIAssistantService.shared
        return combineLatest(queue: .mainQueue(), DictatorInstaller.shared.state, service.enabled |> distinctUntilChanged, service.connection) |> map { state, enabled, connection -> Value? in
            var fields = connection.status.map(connectionFields) ?? [:]
            fields["kind"] = .string(connectionKind(connection))
            var value: [String: Value] = ["installed": .bool(state.app != nil), "enabled": .bool(enabled), "connection": .record(fields)]
            switch state.task {
            case .checking: value["task"] = "checking"
            case let .downloading(percent): value["task"] = "downloading"; value["percent"] = .int(percent)
            case .installing: value["task"] = "installing"
            default: break
            }
            return .record(value)
        } |> distinctUntilChanged
    }

    static func connectionKind(_ c: AIAssistantConnection) -> String { switch c { case .notRunning: return "notRunning"; case .unreachable: return "unreachable"; case .connected: return "connected" } }
    static func connectionFields(_ s: LocalAgentStatus) -> [String: Value] { ["phase": .string(s.phase.rawValue), "ready": .bool(s.ready), "paired": .bool(s.paired), "hasKey": .bool(s.hasKey), "signInEnded": .bool(s.signInEnded)] }
    static func avatarFrom(_ v: Value) -> LocalAgentAvatar? { guard case let .record(f) = v, let e = f["emoji"]?.asString, !e.isEmpty else { return nil }; return LocalAgentAvatar(emoji: e, palette: f["palette"]?.asInt ?? 0, shape: f["shape"]?.asInt ?? 0) }
    public static func avatarValue(_ a: LocalAgentAvatar) -> Value { .record(["emoji": .string(a.emoji), "palette": .int(a.palette), "shape": .int(a.shape)]) }
    public static func agentValue(_ a: LocalAgentCustomAgent) -> Value {
        var f: [String: Value] = ["id": .int(a.id), "name": .string(a.name), "instructions": .string(a.instructions), "speed": .string(a.speed), "avatar": avatarValue(a.avatar), "role": .string(a.role), "routines": .int(a.routines)]
        if let created = a.created { f["created"] = .double(created.timeIntervalSince1970) }
        return .record(f)
    }
    public static func agentFrom(_ v: Value) -> LocalAgentCustomAgent? {
        guard case let .record(f) = v, let id = f["id"]?.asInt, let name = f["name"]?.asString else { return nil }
        return LocalAgentCustomAgent(id: id, name: name, instructions: f["instructions"]?.asString ?? "", speed: f["speed"]?.asString ?? "auto", created: f["created"]?.asDouble.map { Date(timeIntervalSince1970: $0) }, avatar: f["avatar"].flatMap(avatarFrom), role: f["role"]?.asString ?? "", routines: f["routines"]?.asInt ?? 0)
    }
    static func chatIds(_ v: Value) -> [Int64]? { v.asList?.compactMap { if case let .record(f) = $0 { return f["id"]?.asInt.map(Int64.init) }; return $0.asInt.map(Int64.init) } }
    public static func routineValue(_ r: LocalAgentRoutine) -> Value {
        switch r {
        case let .automation(a): return .record(["kind": .string(a.kind.rawValue), "id": .int(a.id), "title": .string(a.title), "instructions": .string(a.instructions), "everyMinutes": .int(a.everyMinutes), "paused": .bool(a.paused), "nextRun": a.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null, "lastResult": a.lastResult.map(Value.string) ?? .null, "chatKey": .string(a.chatKey), "agent": a.agent.map(Value.int) ?? .null])
        case let .hook(h): return .record(["kind": .string("hook"), "id": .int(h.id), "event": .string(h.event), "title": .string(h.title), "instructions": .string(h.instructions), "chats": h.chats.map { .list($0.map { .int(Int($0)) }) } ?? .null, "paused": .bool(h.paused), "runs": .int(h.runs), "agent": h.agent.map(Value.int) ?? .null, "lastRun": h.lastRun.map { .double($0.timeIntervalSince1970) } ?? .null])
        }
    }
    public static func routineFrom(_ v: Value) -> LocalAgentRoutine? {
        guard case let .record(f) = v, let id = f["id"]?.asInt, let kind = f["kind"]?.asString else { return nil }
        let agent = f["agent"]?.asInt, date: (String) -> Date? = { f[$0]?.asDouble.map { Date(timeIntervalSince1970: $0) } }
        if kind == "hook" { return .hook(LocalAgentHook(id: id, event: f["event"]?.asString ?? "", title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", chats: chatIds(f["chats"] ?? .null), paused: f["paused"]?.isTruthy ?? false, runs: f["runs"]?.asInt ?? 0, agent: agent, lastRun: date("lastRun"))) }
        if let k = LocalAgentAutomation.Kind(rawValue: kind) { return .automation(LocalAgentAutomation(id: id, kind: k, title: f["title"]?.asString ?? "", instructions: f["instructions"]?.asString ?? "", everyMinutes: f["everyMinutes"]?.asInt ?? 0, paused: f["paused"]?.isTruthy ?? false, nextRun: date("nextRun"), lastResult: f["lastResult"]?.asString, chatKey: f["chatKey"]?.asString ?? "", agent: agent)) }
        return nil
    }

    public static func installSettings(in hooks: inout LocalAgentHooks, devices: @escaping (_ camera: Bool) -> [(id: String, name: String)]) {
        AppActions.register(.localAgentAppIconsWrite) { context, file in updateDockSettings(accountManager: context.sharedContext.accountManager) { $0.with(\.iconSelected, file) } }
        AppActions.register(.localAgentDoNotTranslateRead) { context, _ in (baseAppSettings(accountManager: context.sharedContext.accountManager) |> take(1)) |> map(\.doNotTranslate) }
        AppActions.register(.localAgentDoNotTranslateWrite) { context, languages in updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(\.doNotTranslate, languages) } }
        AppActions.register(.localAgentAutoDownload) { context, _ in
            context.engine.mediaDownloadSettings() |> take(1) |> map { settings -> [String: Any] in
                func rule(_ peers: AutomaticMediaDownloadCategoryPeers, sized: Bool) -> [String: Any] {
                    var object: [String: Any] = ["private": peers.privateChats, "groups": peers.groupChats, "channels": peers.channels]
                    if sized, let size = peers.fileSize { object["max_mb"] = Int(size) / (1024 * 1024) }
                    return object
                }
                return ["enabled": settings.automaticDownload, "photos": rule(settings.categories.photo, sized: false), "videos": rule(settings.categories.video, sized: true), "files": rule(settings.categories.files, sized: true)]
            }
        }
        AppActions.register(.localAgentSetAutoDownload) { context, input in
            updateMediaDownloadSettingsInteractively(engine: context.engine) { settings in
                var settings = settings
                for rule in input.1 {
                    let path: WritableKeyPath<AutomaticMediaDownloadCategories, AutomaticMediaDownloadCategoryPeers>
                    switch rule.media {
                    case "photos": path = \.photo
                    case "videos": path = \.video
                    default: path = \.files
                    }
                    if let value = rule.privateChats { settings.categories[keyPath: path].privateChats = value }
                    if let value = rule.groups { settings.categories[keyPath: path].groupChats = value }
                    if let value = rule.channels { settings.categories[keyPath: path].channels = value }
                    if let value = rule.maxMegabytes { settings.categories[keyPath: path].fileSize = Int32(value) * 1024 * 1024 }
                }
                if let enabled = input.0 { settings.automaticDownload = enabled }
                return settings
            }
        }

        func base(_ key: String, _ group: String, _ title: String, options: (() -> [String])? = nil, get: @escaping (BaseApplicationSettings) -> Any, set: @escaping (BaseApplicationSettings, Any) -> BaseApplicationSettings) -> LocalAgentAppSetting {
            LocalAgentAppSetting(key: key, group: group, title: title, options: options, read: {
                baseAppSettings(accountManager: $0.sharedContext.accountManager) |> take(1) |> map(get)
            }, write: { context, value in
                updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager) { set($0, value) }
            })
        }
        func baseBool(_ key: String, _ group: String, _ title: String, _ path: WritableKeyPath<BaseApplicationSettings, Bool>) -> LocalAgentAppSetting {
            base(key, group, title, get: { $0[keyPath: path] }, set: { $0.with(path, $1 as? Bool ?? false) })
        }
        func lite(_ key: LiteModeKey, _ title: String) -> LocalAgentAppSetting {
            base("power.\(key.rawValue)", "Power saving", title, get: { $0.liteMode.isEnabled(key: key) }, set: { settings, on in
                settings.updateLiteMode { var mode = $0; mode.keys.removeAll { $0 == key }; if on as? Bool == true { mode.keys.append(key) }; return mode }
            })
        }
        func autoplay(_ key: String, _ title: String, _ path: WritableKeyPath<AutoplayMediaPreferences, Bool>) -> LocalAgentAppSetting {
            LocalAgentAppSetting(key: key, group: key.hasPrefix("stickers") ? "Stickers and emoji" : "Media", title: title, read: {
                autoplayMediaSettings(engine: $0.engine) |> take(1) |> map { $0[keyPath: path] as Any }
            }, write: { context, value in
                updateAutoplayMediaSettingsInteractively(engine: context.engine) { $0.with(path, value as? Bool ?? false) }
            })
        }
        func archive(_ key: String, _ title: String, _ path: WritableKeyPath<GlobalPrivacySettings, Bool>) -> LocalAgentAppSetting {
            LocalAgentAppSetting(key: key, group: "Archive", title: title, read: {
                $0.engine.privacy.requestAccountPrivacySettings() |> take(1) |> map { $0.globalSettings[keyPath: path] as Any }
            }, write: { context, value in
                context.engine.privacy.requestAccountPrivacySettings() |> take(1) |> mapToSignal { privacy -> Signal<Void, NoError> in
                    var settings = privacy.globalSettings
                    settings[keyPath: path] = value as? Bool ?? false
                    return Signal<Void, NoError> { subscriber in
                        context.engine.privacy.updateGlobalPrivacySettings(settings: settings).start(completed: { subscriber.putNext(()); subscriber.putCompletion() })
                    }
                }
            })
        }
        func device(_ key: String, _ title: String, camera: Bool, path: WritableKeyPath<VoiceCallSettings, String?>) -> LocalAgentAppSetting {
            LocalAgentAppSetting(key: key, group: "Calls", title: title, options: { ["default"] + devices(camera).map(\.name) }, read: {
                voiceCallSettings($0.sharedContext.accountManager) |> take(1) |> map { settings -> Any in
                    guard let id = settings[keyPath: path] else { return "default" }
                    return devices(camera).first { $0.id == id }?.name ?? "default"
                }
            }, write: { context, value in
                let id = devices(camera).first { $0.name == value as? String }?.id
                return updateVoiceCallSettingsSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(path, id) }
            })
        }
        func mainSetting(_ key: String, _ group: String, _ title: String, options: (() -> [String])? = nil, get: @escaping () -> Any, set: @escaping (Any) -> Void) -> LocalAgentAppSetting {
            let main = Signal<Void, NoError>.single(()) |> deliverOnMainQueue
            return LocalAgentAppSetting(key: key, group: group, title: title, options: options,
                read: { _ in main |> map { get() } }, write: { _, value in main |> map { set(value) } })
        }
        func fast(_ key: String, _ group: String, _ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> LocalAgentAppSetting {
            mainSetting(key, group, title, get: get, set: { set($0 as? Bool ?? false) })
        }
        func fastEnum<T: Equatable>(_ key: String, _ group: String, _ title: String, _ table: [(String, T)], get: @escaping () -> T, set: @escaping (T) -> Void) -> LocalAgentAppSetting {
            mainSetting(key, group, title, options: { table.map(\.0) }, get: {
                table.first { $0.1 == get() }?.0 ?? table[0].0
            }, set: { value in
                set(table.first { $0.0 == "\(value)" }?.1 ?? table[0].1)
            })
        }
        func spelling(_ key: String, _ defaultsKey: String, _ title: String) -> LocalAgentAppSetting {
            let name = defaultsKey + "TGGrowingTextView"
            return fast(key, "Spelling and grammar", title, get: { UserDefaults.settings.bool(forKey: name) }, set: { UserDefaults.settings.set($0, forKey: name) })
        }
        let sendKeys: [(String, SendingType)] = [("enter", .enter), ("cmd_enter", .cmdEnter)]
        let forceTouch: [(String, ForceTouchAction)] = [("react", .react), ("reply", .reply), ("edit", .edit), ("forward", .forward), ("preview_media", .previewMedia)]
        let suggestions = LoomAppDataAccountBackend.suggestionModes
        let batteryLevels = stride(from: 10, through: 100, by: 10).map(String.init)
        hooks.appSettings = [
            baseBool("power.saving", "Power saving", "Power saving mode (stops most animations)", \.liteMode.enabled),
            base("power.low_battery", "Power saving", "Turn power saving on below this battery percent (100 = always on battery)", options: { batteryLevels }, get: { String($0.liteMode.lowBatteryPercent) }, set: { settings, value in
                settings.with(\.liteMode.lowBatteryPercent, Int32("\(value)") ?? 100)
            }),
            lite(.video, "Autoplay videos"),
            lite(.gif, "Autoplay GIFs"),
            lite(.stickers, "Animated stickers"),
            lite(.emoji, "Animated emoji"),
            lite(.emoji_effects, "Emoji effects"),
            lite(.animations, "Interface animations"),
            lite(.menu_animations, "Menu animations"),
            lite(.blur, "Blur effects"),
            baseBool("power.liquid_glass", "Power saving", "Liquid glass", \.liteMode.liquidGlassEnabled),
            LocalAgentAppSetting(key: "stickers.suggest_by_emoji", group: "Stickers and emoji", title: "Suggest stickers by emoji", options: { suggestions.map(\.0) }, read: {
                $0.engine.stickerPreferences() |> take(1) |> map { settings -> Any in suggestions.first { $0.1 == settings.emojiStickerSuggestionMode }?.0 ?? "all" }
            }, write: { context, value in
                context.engine.updateStickerPreferences { $0.with(\.emojiStickerSuggestionMode, suggestions.first { $0.0 == "\(value)" }?.1 ?? .all) }
            }),
            LocalAgentAppSetting(key: "stickers.dynamic_order", group: "Stickers and emoji", title: "Sort sticker sets by last use", read: {
                $0.engine.stickerPreferences() |> take(1) |> map { $0.dynamicPackOrder as Any }
            }, write: { context, value in
                context.engine.updateStickerPreferences { $0.with(\.dynamicPackOrder, value as? Bool ?? false) }
            }),
            autoplay("stickers.loop_animated", "Loop animated stickers", \.loopAnimatedStickers),
            baseBool("emoji.suggest", "Stickers and emoji", "Suggest emoji while typing", \.predictEmoji),
            baseBool("emoji.large", "Stickers and emoji", "Large emoji in messages", \.bigEmoji),
            autoplay("media.autoplay_gifs", "Autoplay GIFs", \.gifs),
            autoplay("media.autoplay_videos", "Autoplay videos", \.videos),
            autoplay("media.sound_on_hover", "Play video sound on hover", \.soundOnHover),
            autoplay("media.preload_videos", "Preload videos", \.preloadVideos),
            baseBool("media.high_quality_stories", "Media", "High-quality stories", \.highQualityStories),
            device("calls.microphone", "Microphone", camera: false, path: \.audioInputDeviceId),
            device("calls.camera", "Camera", camera: true, path: \.cameraInputDeviceId),
            LocalAgentAppSetting(key: "calls.noise_suppression", group: "Calls", title: "Noise suppression", read: {
                voiceCallSettings($0.sharedContext.accountManager) |> take(1) |> map { $0.noiseSuppression as Any }
            }, write: { context, value in
                updateVoiceCallSettingsSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(\.noiseSuppression, value as? Bool ?? true) }
            }),
            baseBool("app.calls_tab", "App", "Show the Calls tab", \.showCallsTab),
            baseBool("app.menu_bar_icon", "App", "Show the icon in the menu bar", \.statusBar),
            baseBool("app.sidebar", "App", "Show the sidebar with stickers, GIFs and emoji", \.sidebar),
            baseBool("app.translate_bar", "App", "Offer to translate chats in other languages", \.translateChats),
            archive("archive.new_chats", "Archive and mute new chats from people not in contacts", \.automaticallyArchiveAndMuteNonContacts),
            archive("archive.keep_unmuted", "Keep unmuted archived chats in the archive", \.keepArchivedUnmuted),
            archive("archive.keep_folders", "Keep archived chats from folders in the archive", \.keepArchivedFolders),
            fastEnum("input.send_with", "Input", "Send messages with Enter or with Cmd+Enter (the other one starts a new line)", sendKeys, get: { DeviceSettings.sendingType }, set: DeviceSettings.changeSendingType),
            spelling("input.spell_check", "ContinuousSpellCheckingEnabled", "Check spelling while typing"),
            spelling("input.grammar_check", "GrammarCheckingEnabled", "Check grammar with spelling"),
            spelling("input.auto_correct", "AutomaticSpellingCorrectionEnabled", "Correct spelling automatically"),
            fast("emoji.replace", "Stickers and emoji", "Replace text smileys like :) with emoji when sending", get: { DeviceSettings.isPossibleReplaceEmojies }, set: DeviceSettings.toggleAutomaticReplaceEmojies),
            fast("app.in_app_sounds", "App", "In-app sounds (sent message, polls, dictation)", get: { DeviceSettings.inAppSounds }, set: DeviceSettings.toggleInAppSouds),
            fast("app.copy_formatting", "App", "Copy text formatting along with the text", get: { DeviceSettings.enableRTF }, set: { DeviceSettings.enableRTF = $0 }),
            fast("app.show_ids", "App", "Show user, group and channel IDs in profiles", get: { DeviceSettings.canViewPeerId }, set: { DeviceSettings.canViewPeerId = $0 }),
            fastEnum("app.force_touch", "App", "What a Force Touch click on a message does", forceTouch, get: { DeviceSettings.forceTouchAction }, set: DeviceSettings.toggleForceTouchAction),
            LocalAgentAppSetting(key: "app.preview_chats", group: "App", title: "Click a chat's unread badge to preview it without marking it as read", read: {
                additionalSettings(accountManager: $0.sharedContext.accountManager) |> take(1) |> map { $0.previewChats as Any }
            }, write: { context, value in
                updateAdditionalSettingsInteractively(accountManager: context.sharedContext.accountManager) { $0.with(\.previewChats, value as? Bool ?? false) }
            }),
            fast("media.send_large_photos", "Media", "Send photos in high quality", get: { DeviceSettings.sendLargePhotos }, set: DeviceSettings.sendLargePhotos),
        ]
    }
}

private let aiAccessChangedNotification = Notification.Name("AIAgentAccessLoomChanged")
private final class LoomAIRequestBox { let disposable = MetaDisposable(); deinit { disposable.dispose() } }
private final class LoomAIDictatorState { var prepared = false }
private final class LoomAITaskState { let stopRequest = MetaDisposable(); var completed: [String: Value] = [:]; var subscription = UUID(); deinit { stopRequest.dispose() } }

private final class LoomAIConnectSession {
    private let service = AIAssistantService.shared, request = MetaDisposable()
    private var accepted = false, ended = false
    func observe(isPresented: @escaping () -> Bool, update: @escaping (Value) -> Void) -> () -> Void {
        let s = (service.connection |> map { $0.status?.paired == true } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] paired in
            DispatchQueue.main.async { [weak self] in guard let self, !self.ended, isPresented() else { return }; self.accepted = self.accepted || paired; update(.bool(paired)) }
        })
        return { [weak self] in s.dispose(); self?.end() }
    }
    func accept(_ call: LoomCall, isPresented: Bool) {
        guard !ended, isPresented else { call.fail(.string("cancelled")); return }
        call.waiveTimeout()
        let p = (service.pair() |> deliverOnMainQueue).start(next: { [weak self] _ in self?.accepted = true; call.reply(.string("paired")) }, error: { call.fail(LoomAppDataAIAssistant.errorValue($0)) })
        call.onCancel { p.dispose() }; request.set(ActionDisposable { p.dispose(); call.fail(.string("cancelled")) })
    }
    func end() {
        guard !ended else { return }; ended = true; request.dispose()
        if !accepted && service.currentConnection.status?.paired != true { _ = service.declinePairing().start() }
    }
}

private final class LoomAISettingsState {
    private static let finishSoundKey = "ai_assistant_finish_sound"
    private static var lastSoundPlayed: Date?
    private let service = AIAssistantService.shared, disposables = DisposableSet()
    private var connection: AIAssistantConnection, enabled: Bool, providers = AIAssistantService.fallbackProviders
    private var learnUsageOverride: Bool?, deepMemoryOverride: Bool?, savedProvider: String?
    private var subscribers: [Int: (Value) -> Void] = [:], nextId = 0, started = false

    init() { connection = service.currentConnection; enabled = service.isEnabled }
    deinit { disposables.dispose() }
    private static var finishSoundEnabled: Bool {
        get { UserDefaults.settings.object(forKey: finishSoundKey) as? Bool ?? true }
        set { UserDefaults.settings.set(newValue, forKey: finishSoundKey) }
    }
    private static func playFinishSound() {
        guard finishSoundEnabled else { return }; let now = Date()
        if let last = lastSoundPlayed, now.timeIntervalSince(last) < 1.5 { return }
        lastSoundPlayed = now; if let sound = Platform.current.sounds.sound(named: "Glass") { sound.volume = 0.35; sound.play() }
    }
    func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextId; nextId += 1; subscribers[id] = update; update(value); start()
        return { [weak self] in self?.subscribers[id] = nil }
    }
    private func start() {
        guard !started else { return }; started = true
        disposables.add(combineLatest(queue: .mainQueue(), service.connection, service.enabled).start(next: { [weak self] c, e in
            guard let self else { return }
            self.connection = c; self.enabled = e; self.savedProvider = nil
            if let s = c.status { if self.learnUsageOverride == s.learnUsage { self.learnUsageOverride = nil }; if self.deepMemoryOverride == s.deepMemory { self.deepMemoryOverride = nil } }
            self.publish()
        }))
        disposables.add((service.providers() |> deliverOnMainQueue).start(next: { [weak self] p in guard let self, !p.isEmpty else { return }; self.providers = p; self.publish() }))
    }
    private var value: Value {
        let status = connection.status.map { s -> Value in
            let upd = s.appUpdate.map { Value.record(["version": .string($0.version), "build": .int($0.build), "state": .string($0.state)]) }
            return .record(LoomAppDataAIAssistant.connectionFields(s).merging(["detail": .string(s.detail), "pairingRequested": .bool(s.pairingRequested), "provider": .string(s.provider), "providerTitle": .string(s.providerTitle), "model": .string(s.model), "voice": .bool(s.voice), "learnUsage": .bool(s.learnUsage), "deepMemory": s.deepMemory.map(Value.bool) ?? .null, "appUpdate": upd ?? .null], uniquingKeysWith: { _, v in v }))
        }
        return .record([
            "connection": .string(LoomAppDataAIAssistant.connectionKind(connection)), "status": status ?? .null, "enabled": .bool(enabled),
            "deepMemoryOverride": deepMemoryOverride.map(Value.bool) ?? .null, "learnUsageOverride": learnUsageOverride.map(Value.bool) ?? .null,
            "savedProvider": savedProvider.map(Value.string) ?? .null, "finishSound": .bool(Self.finishSoundEnabled), "lockWithMac": .bool(LocalAgentLockPolicy.locksWithScreen),
            "providers": .list(providers.map { .record(["id": .string($0.id), "title": .string($0.title), "keyPage": .string($0.keyPage), "local": .bool($0.isLocal), "signIn": .bool($0.isSignIn)]) }),
        ])
    }
    private func publish() { let v = value; subscribers.values.forEach { $0(v) } }
    func set(_ key: String, _ on: Bool, event: String, call: LoomCall) {
        switch key {
        case "lockWithMac": LocalAgentLockPolicy.locksWithScreen = on
        case "finishSound": Self.finishSoundEnabled = on; if on { Self.playFinishSound() }
        case "learnUsage": learnUsageOverride = on; updateMemory(learnUsage: on, deep: nil, event: event, call: call)
        case "deepMemory": guard connection.status?.deepMemory != nil else { return }; deepMemoryOverride = on; updateMemory(learnUsage: nil, deep: on, event: event, call: call)
        default: return
        }
        publish()
    }
    private func updateMemory(learnUsage: Bool?, deep: Bool?, event: String, call: LoomCall) {
        disposables.add((service.setMemorySettings(learnUsage: learnUsage, deep: deep) |> deliverOnMainQueue).start(next: { [weak self] r in
            guard let self else { return }
            if learnUsage != nil { self.learnUsageOverride = self.connection.status?.learnUsage == r.learnUsage ? nil : r.learnUsage }
            if deep != nil { self.deepMemoryOverride = self.connection.status?.deepMemory == r.deep ? nil : r.deep }
            self.publish()
        }, error: { [weak self] e in
            guard let self else { return }; self.learnUsageOverride = nil; self.deepMemoryOverride = nil; self.publish()
            if !event.isEmpty { call.send(event, [LoomAppDataAIAssistant.errorValue(e)]) }
        }))
    }
    func saveCredentials(provider: String, key: String?, event: String, call: LoomCall) {
        guard let key = key ?? (providers.contains { $0.id == provider && ($0.isLocal || $0.isSignIn) } ? "" : nil) else { return call.send(event, [LoomAppDataAIAssistant.errorValue(.unavailable)]) }
        disposables.add((service.updateCredentials(provider: provider, apiKey: key) |> deliverOnMainQueue).start(error: { call.send(event, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { [weak self] in self?.savedProvider = provider; self?.publish(); call.send(event, [.null]) }))
    }
    func disconnect() { disposables.add(service.disconnect().start()) }
}

extension LoomAppDataAccountBackend {
    fileprivate func aiScreenObject<T: AnyObject>(_ key: String, call: LoomCall, make: () -> T) -> T { (hooks.screenHostObject(key, call, make) as? T) ?? make() }
}

extension LoomAppDataAIAssistant: LoomAssistantFeatures {
    private static func aiChangeAccess(_ key: String, _ f: (inout AIAgentAccess) -> Void) {
        var access = AIAgentAccessStore.shared.access(for: key); f(&access); AIAgentAccessStore.shared.set(access, for: key)
        NotificationCenter.default.post(name: aiAccessChangedNotification, object: nil)
    }
    private static func aiAccessFields(for key: String) -> [String: Value] {
        let a = AIAgentAccessStore.shared.access(for: key); return ["level": .string(a.level.rawValue), "folders": .list(a.folders.map { .int(Int($0)) })]
    }
    private static func aiAccessListValue(_ agents: [LocalAgentCustomAgent]) -> Value {
        let gk = AIAgentAccess.key(agent: nil); var g = aiAccessFields(for: gk); g["key"] = .string(gk)
        return .record(["general": .record(g), "agents": .list(agents.map { a in let k = AIAgentAccess.key(agent: a.id), ac = AIAgentAccessStore.shared.access(for: k); return .record(["id": .int(a.id), "key": .string(k), "name": .string(a.name), "level": .string(ac.level.rawValue), "folderCount": .int(ac.folders.count)]) })])
    }
    private static func aiSaveRoutine(_ r: LocalAgentRoutine, title: String, instructions: String, everyMinutes: Int, nextRun: Double, chats: Value) -> Signal<LocalAgentRoutine, LocalAgentError> {
        switch r {
        case let .automation(a):
            let every = everyMinutes != a.everyMinutes ? everyMinutes : nil
            let at = nextRun > 0 && abs(nextRun - (a.nextRun?.timeIntervalSince1970 ?? 0)) >= 0.001 ? Date(timeIntervalSince1970: nextRun) : nil
            return AIAssistantService.shared.perform { $0.updateAutomation(id: a.id, title: title != a.title ? title : nil, instructions: instructions != a.instructions ? instructions : nil, everyMinutes: every, at: at).map { .automation($0) } }
        case let .hook(h):
            let ids = LoomAppDataAIAssistant.chatIds(chats)
            return AIAssistantService.shared.perform { $0.updateHook(id: h.id, title: title != h.title ? title : nil, instructions: instructions != h.instructions ? instructions : nil, chats: ids != h.chats ? .some(ids) : nil).map { .hook($0) } }
        }
    }
    private static func dictatorTaskValue(_ t: DictatorTask) -> Value {
        switch t {
        case .idle: return .record(["kind": .string("idle")]); case .checking: return .record(["kind": .string("checking")])
        case let .downloading(p): return .record(["kind": .string("downloading"), "progress": .int(p)])
        case .installing: return .record(["kind": .string("installing")]); case .quitting: return .record(["kind": .string("quitting")]); case .removing: return .record(["kind": .string("removing")])
        }
    }
    private static func dictatorNoticeValue(_ n: DictatorNotice?) -> Value {
        switch n {
        case .none: return .null; case .upToDate: return .record(["kind": .string("upToDate")]); case .local: return .record(["kind": .string("local")]); case .uninstalled: return .record(["kind": .string("uninstalled")])
        case let .installed(t): return .record(["kind": .string("installed"), "title": .string(t)]); case let .updated(t): return .record(["kind": .string("updated"), "title": .string(t)])
        case let .failed(t): return .record(["kind": .string("failed"), "title": .string(t)])
        case let .available(r): return .record(["kind": .string("available"), "version": .string(r.version), "build": .int(r.build), "length": r.length > 0 ? .int(Int(r.length)) : .null])
        }
    }

    package static func observe(_ requestRead: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        switch requestRead.fields {
        case .aiAutomationMarkdown(let inputText):
            let text = inputText ?? ""; emit(LoomAppDataAIAssistant.literalMarkdown(text))
            guard let req = LoomAppDataAIAssistant.parseMarkdown(text, completion: { if let v = $0 { emit(v) } }) else { return {} }
            return { req.cancel() }
        case .aiAccessList:
            var agents: [LocalAgentCustomAgent] = []; let publish = { emit(Self.aiAccessListValue(agents)) }; publish()
            let obs = NotificationCenter.default.addObserver(forName: aiAccessChangedNotification, object: nil, queue: .main) { _ in publish() }
            let d = (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: { agents = $0; publish() })
            return { d.dispose(); NotificationCenter.default.removeObserver(obs) }
        case .aiAccessGet(let inputKey):
            let key = inputKey, publish = { emit(.record(Self.aiAccessFields(for: key))) }; publish()
            let obs = NotificationCenter.default.addObserver(forName: aiAccessChangedNotification, object: nil, queue: .main) { _ in publish() }
            return { NotificationCenter.default.removeObserver(obs) }
        case .aiGroupAgents(let inputRevision):
            guard let rev = inputRevision else { return {} }
            return (AIAssistantService.shared.perform { $0.agents() } |> deliverOnMainQueue).start(next: {
                emit(.record(["revision": .int(rev), "items": .list($0.map { .record(["id": .int($0.id), "name": .string($0.name)]) }), "error": .null]))
            }, error: { emit(.record(["revision": .int(rev), "items": .null, "error": LoomAppDataAIAssistant.errorValue($0)])) }).dispose
        case .aiPairingStatus:
            let isPresented = backend.hooks.isModalPresented
            return backend.aiScreenObject("ai.connect", call: call) { LoomAIConnectSession() }.observe(isPresented: { isPresented(call) }, update: emit)
        case .dictatorStatus:
            let st = backend.aiScreenObject("ai.dictator", call: call) { LoomAIDictatorState() }, installer = DictatorInstaller.shared, service = AIAssistantService.shared, dataFolder = LocalAgentPermissions.defaultURL.deletingLastPathComponent()
            if !st.prepared { st.prepared = true; installer.refresh(); if case .available = installer.value.notice {} else if installer.value.task == .idle { installer.clearNotice() } }
            return (combineLatest(installer.state, service.enabled, service.connection) |> deliverOnMainQueue).start(next: { s, enabled, c in
                var conn = c.status.map(LoomAppDataAIAssistant.connectionFields) ?? [:]; conn["kind"] = .string(LoomAppDataAIAssistant.connectionKind(c))
                emit(.record(["app": s.app.map { .record(["path": .string($0.url.path), "version": .string($0.version), "build": .int($0.build), "running": .bool($0.running)]) } ?? .null, "task": Self.dictatorTaskValue(s.task), "notice": Self.dictatorNoticeValue(s.notice), "connection": .record(conn), "enabled": .bool(enabled), "managesApp": .bool(DictatorInstaller.managesApp), "dataPath": .string(dataFolder.path), "homePath": .string(FileManager.default.homeDirectoryForCurrentUser.path)]))
            }).dispose
        case .aiTaskDetail(let inputRevision):
            guard case let .record(initial)? = backend.hooks.screenState("initialTask", call), let id = initial["id"]?.asInt else { return {} }
            let rev = inputRevision, account = backend.engine.account.peerId.toInt64()
            return (AIAssistantService.shared.perform(account: account) { $0.taskDetail(id: id) } |> deliverOnMainQueue).start(next: { emit(LoomAppDataAIAssistant.taskReply(revision: rev, detail: $0, now: Int(Date().timeIntervalSince1970))) }, error: { emit(LoomAppDataAIAssistant.taskReply(revision: rev, detail: nil, error: $0, now: 0)) }).dispose
        case .aiTaskMarkdown(let inputTexts):
            let state = backend.aiScreenObject("ai.task", call: call) { LoomAITaskState() }, inputs = inputTexts
            let positions = Dictionary(grouping: inputs.indices.filter { !inputs[$0].isEmpty }) { inputs[$0] }
            state.completed = state.completed.filter { positions[$0.key] != nil }
            var values = inputs.map { state.completed[$0] ?? LoomAppDataAIAssistant.literalMarkdown($0) }, requests: [DocumentCancellation] = []
            let sub = UUID(); state.subscription = sub
            for (text, indices) in positions where state.completed[text] == nil {
                let placeholder = values[indices[0]]
                if let req = LoomAppDataAIAssistant.parseMarkdown(text, completion: { [weak state] r in
                    DispatchQueue.main.async { [weak state] in
                        guard let state, state.subscription == sub else { return }
                        let value = r ?? placeholder; state.completed[text] = value
                        if value != placeholder { for i in indices { values[i] = value }; emit(.list(values)) }
                    }
                }) { requests.append(req) }
            }
            emit(.list(values))
            return { [weak state] in state?.subscription = UUID(); requests.forEach { $0.cancel() } }
        case .aiSettings: return backend.aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.observe(emit)
        default: return nil
        }
    }

    package static func perform(_ requestAction: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch requestAction.fields {
        case .aiAccessSetLevel(let inputKey, let inputLevel): if let l = AIAgentAccess.Level(rawValue: inputLevel) { Self.aiChangeAccess(inputKey) { $0.level = l } }
        case .aiAccessSetFolders(let inputKey, let inputFolders): Self.aiChangeAccess(inputKey) { $0.folders = (inputFolders ?? []).compactMap { if case let .record(f) = $0, case let .int(id)? = f["folderId"] { return Int32(id) }; return nil } }
        case .aiSaveAgent(let inputEvent, let id, let inputName, let inputInstructions, let inputAvatar):
            let ev = inputEvent, name = inputName, instr = inputInstructions, av = LoomAppDataAIAssistant.avatarFrom(inputAvatar)
            _ = (AIAssistantService.shared.perform { $0.saveAgent(id: id, name: name, instructions: instr, avatar: av, speed: nil) } |> deliverOnMainQueue).start(next: { call.send(ev, [.string(""), LoomAppDataAIAssistant.agentValue($0)]) }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) })
        case .aiSaveRoutine(let inputEvent, let inputRoutine, let inputTitle, let inputInstructions, let inputEveryMinutes, let inputNextRun, let inputChats):
            guard let r = LoomAppDataAIAssistant.routineFrom(inputRoutine) else { return true }; let ev = inputEvent
            _ = (Self.aiSaveRoutine(r, title: inputTitle, instructions: inputInstructions, everyMinutes: inputEveryMinutes, nextRun: inputNextRun, chats: inputChats) |> deliverOnMainQueue).start(next: { call.send(ev, [.string(""), LoomAppDataAIAssistant.routineValue($0)]) }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) })
        case .aiDeclinePairing: (backend.hooks.hostObject("ai.connect", call) as? LoomAIConnectSession)?.end()
        case .aiSetAutomationPaused(let inputEvent, let inputId, let inputPaused):
            let id = inputId; let ev = inputEvent, paused = Value.bool(inputPaused), acc = backend.engine.account.peerId.toInt64()
            backend.aiScreenObject("ai.automation.req", call: call) { LoomAIRequestBox() }.disposable.set((AIAssistantService.shared.perform(account: acc) { $0.pauseAutomation(id: id, paused: paused.isTruthy) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), paused]) }, completed: { call.send(ev, [.string(""), paused]) }))
        case .aiDeleteAutomation(let inputEvent, let inputId):
            let id = inputId; let ev = inputEvent, acc = backend.engine.account.peerId.toInt64()
            backend.aiScreenObject("ai.automation.req", call: call) { LoomAIRequestBox() }.disposable.set((AIAssistantService.shared.perform(account: acc) { $0.removeAutomation(id: id) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { call.send(ev, [.string("")]) }))
        case .aiWriteShortcut(let inputEvent, let inputDescription, let inputScript):
            let ev = inputEvent, desc = inputDescription, script = inputScript.isEmpty ? nil : inputScript, sigs = LocalAgentActionService.actionSignatures
            let written: Signal<AIShortcut, LocalAgentError> = AIAssistantService.shared.perform { c in AIShortcutEditing.write(desc, current: script, tools: LocalAgentCatalog.tools) { c.shortcut(description: $0, current: $1, actions: sigs) } }
            backend.aiScreenObject("ai.shortcut.write", call: call) { LoomAIRequestBox() }.disposable.set((written |> deliverOnMainQueue).start(next: { g in
                let p = AIShortcutScript.check(g.script, tools: LocalAgentCatalog.tools).map { Value.record(["line": .int($0.line), "message": .string($0.message)]) } ?? .string("")
                call.send(ev, [.string(""), .record(["title": .string(g.title), "icon": .string(g.icon), "script": .string(g.script), "problem": p])])
            }, error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0), .null]) }))
        case .dictatorOpen: DictatorInstaller.shared.open()
        case .dictatorCheck: DictatorInstaller.shared.checkForUpdates(account: backend.engine.account)
        case .dictatorShowInFinder(let inputShowData):
            if let url = inputShowData ? LocalAgentPermissions.defaultURL.deletingLastPathComponent() : DictatorInstaller.shared.value.app?.url, FileManager.default.fileExists(atPath: url.path) { Platform.current.workspace.activateFileViewerSelecting([url]) }
        case .dictatorUninstall: DictatorInstaller.shared.uninstall()
        case .aiStopTask(let inputEvent):
            guard case let .record(initial)? = backend.hooks.screenState("initialTask", call), let id = initial["id"]?.asInt else { return true }
            let ev = inputEvent, acc = backend.engine.account.peerId.toInt64()
            backend.aiScreenObject("ai.task", call: call) { LoomAITaskState() }.stopRequest.set((AIAssistantService.shared.perform(account: acc) { $0.stopTask(id: id) } |> deliverOnMainQueue).start(error: { call.send(ev, [LoomAppDataAIAssistant.errorValue($0)]) }, completed: { call.send(ev, [.null]) }))
        case .aiSet(let inputKey, let inputOn, let inputEvent): backend.aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.set(inputKey, inputOn, event: (inputEvent ?? ""), call: call)
        case .aiCheckKey(let inputEvent): call.send(inputEvent, [backend.hooks.secretText("ai.settings.key", call).map { .bool($0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) } ?? .null])
        case .aiSaveCredentials(let inputEvent, let inputProvider): backend.aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.saveCredentials(provider: inputProvider, key: backend.hooks.secretText("ai.settings.key", call)?.trimmingCharacters(in: .whitespacesAndNewlines), event: inputEvent, call: call)
        case .aiDisconnect: backend.aiScreenObject("ai.settings", call: call) { LoomAISettingsState() }.disconnect()
        default: return false
        }
        return true
    }

    package static func write(_ requestWrite: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if requestWrite.operation == .aiAcceptPairing { backend.aiScreenObject("ai.connect", call: call) { LoomAIConnectSession() }.accept(call, isPresented: backend.hooks.isModalPresented(call)); return true }
        return false
    }
}
