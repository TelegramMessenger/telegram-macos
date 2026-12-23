import CLoomHost
import Foundation
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientSettings {
    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool
    private let proxy: Signal<Value, NoError>
    private let content: Signal<ContentSettingsConfiguration?, NoError>
    private let skins: ClientSkins
    private var values: [String: ValuePromise<Value>] = [:]
    private var settingsMap: [String: LoomAppSetting] = [:]
    private let storage = ValuePromise<Value>(ignoreRepeated: true)
    private let theme = ValuePromise<Value>(ignoreRepeated: true)
    private let stickersPrefs = ValuePromise<Value>(["suggest": "all", "loop": true, "dynamicOrder": true], ignoreRepeated: true)
    private let foldersSidebar = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let foldersTags = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let languageSync = MetaDisposable()

    private var autoDownload = true
    private var autoplayGifs = true
    private var autoplayVideos = true
    private var downloadFolder = "~/Downloads"
    private var selectedTheme = "system"
    private var bubbled = true
    private var fontSize = 13
    private var fontFamily = "system"
    private var stickerSuggest = "all"
    private var stickerLoop = true
    private var stickerDynamicOrder = true
    private var currentLanguage = ClientLanguage.system.identifier

    init(_ account: Account, engine: TelegramEngine, sample: Bool, proxy: Signal<Value, NoError>, content: Signal<ContentSettingsConfiguration?, NoError>, skins: ClientSkins) {
        self.account = account
        self.engine = engine
        self.sample = sample
        self.proxy = proxy
        self.content = content
        self.skins = skins
        selectedTheme = Screen.theme == "Night" ? "nightAccent" : "dayClassic"
        registerDefaults()
        publishStorage()
        publishTheme()
        if !sample {
            languageSync.set(engine.localization.synchronizedLocalizationListState().start())
        }
    }

    deinit {
        languageSync.dispose()
    }

    private func registerDefaults() {
        register("power.saving", .bool, .bool(false))
        register("power.low_battery", .int(10...100, step: 10), .int(20))
        register("power.liquid_glass", .bool, .bool(true))
        register("power.keys", .subset(["video", "gif", "stickers", "emoji", "emoji_effects", "animations", "blur", "menu_animations"]), .list([]))
        register("input.spell_check", .bool, .bool(true))
        register("input.grammar_check", .bool, .bool(false))
        register("input.auto_correct", .bool, .bool(false))
        register("emoji.replace", .bool, .bool(true))
        register("emoji.suggest", .bool, .bool(true))
        register("emoji.large", .bool, .bool(true))
        register("app.contacts_tab", .bool, .bool(true))
        register("app.calls_tab", .bool, .bool(true))
        register("app.menu_bar_icon", .bool, .bool(false))
        register("app.preview_chats", .bool, .bool(false))
        register("app.copy_formatting", .bool, .bool(true))
        register("media.send_large_photos", .bool, .bool(false))
        register("app.force_touch", .choice(["reply", "edit", "forward", "react"]), .string("reply"))
        register("input.send_with", .choice(["enter", "cmd_enter"]), .string("enter"))
        register("app.show_ids", .bool, .bool(false))
        register("app.interface_scale", .choice(["100", "110", "125", "150"]), .string("100"))
        register("app.folder_tabs", .choice(["default", "text", "icons", "both"]), .string("default"))
    }

    private func register(_ key: String, _ kind: LoomAppSetting.Kind, _ initial: Value) {
        let promise = ValuePromise<Value>(initial, ignoreRepeated: true)
        values[key] = promise
        settingsMap[key] = LoomAppSetting(key, kind, observe: { emit in
            let disposable = (promise.get() |> deliverOnMainQueue).start(next: emit)
            return { disposable.dispose() }
        }, write: { value in
            promise.set(value)
        })
    }

    func setting(_ key: String) -> LoomAppSetting? { settingsMap[key] }

    var languageName: String {
        let code = currentLanguage.isEmpty ? "en" : currentLanguage
        return (Locale.current.localizedString(forLanguageCode: code) ?? "English").capitalized
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case .features:
            return .single(["assistantTab": false, "plugins": false, "loomDeveloper": false, "aiTools": false])
        case .shortcuts:
            return .single(["overrides": [], "custom": [], "commands": []])
        case .locale:
            return .single(["dates": ["shortMonths": ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], "longMonths": ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]]])
        case .speech:
            return .single(["ready": true, "available": false])
        case .dataStorage:
            return combineLatest(queue: .mainQueue(), storage.get(), proxy, content) |> map { state, proxy, content in
                var fields = state.fields ?? [:]
                let enabled = proxy.fields?["enabled"]?.isTruthy == true
                fields["proxy"] = .string(enabled ? "socks5" : "disabled")
                fields["canSensitive"] = .bool(content?.canAdjustSensitiveContent == true)
                fields["sensitive"] = .bool(content?.sensitiveContentEnabled == true)
                return .record(LoomRecord(fields))
            }
        case .themeCatalog:
            return theme.get()
        case .skinCatalog:
            return skins.catalog.get()
        case .languages:
            return languages()
        case .stickerPreferences:
            return stickersPrefs.get()
        case let .stickerPacks(kind):
            return stickerPacks(kind: kind)
        case .featuredStickers:
            return .single([])
        case .quickReaction:
            return .single(["selected": ["emoji": "👍"], "fallback": ["emoji": "👍"]])
        case .foldersList:
            return folders()
        case .limits:
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
                |> mapToSignal { [engine] peer -> Signal<Value, NoError> in
                    let isPremium = peer?.isPremium == true
                    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: isPremium)) |> map { limits in
                        ["premium": .bool(isPremium), "current": ["folders": .int(Int(limits.maxFoldersCount))], "max": ["folders": .int(Int(limits.maxFoldersCount))]]
                    }
                }
        default:
            return nil
        }
    }

    func perform(_ fields: LoomActionRequest.Fields) -> Bool {
        switch fields {
        case let .setAutoDownload(on):
            autoDownload = on
            publishStorage()
        case let .setAutoplayGifs(on):
            autoplayGifs = on
            publishStorage()
        case let .setAutoplayVideos(on):
            autoplayVideos = on
            publishStorage()
        case let .setDownloadFolder(path):
            if !path.isEmpty {
                downloadFolder = path
                publishStorage()
            }
        case .toggleDark:
            let nextDark = Screen.theme != "Night"
            selectedTheme = nextDark ? "nightAccent" : "dayClassic"
            Screen.theme = nextDark ? "Night" : "Day"
            publishTheme()
            loom_host_redraw()
        case let .themeBubbles(on):
            bubbled = on
            publishTheme()
        case let .themeFontSize(size):
            fontSize = size
            publishTheme()
        case let .themeFontFamily(id):
            fontFamily = id
            publishTheme()
        case let .foldersSetSidebar(on):
            foldersSidebar.set(on)
        case let .foldersSetTags(on):
            foldersTags.set(on)
        case let .foldersRemove(id):
            if let filterId = Int32(id) {
                let _ = engine.peers.updateChatListFiltersInteractively { $0.filter { $0.id != filterId } }.start()
            }
        case let .chooseSkin(id):
            skins.choose(id)
            publishTheme()
        case .importSkin:
            importSkinPanel()
        case let .manageSkin(action, id, _):
            if action == "import" {
                importSkinPanel()
            } else if action == "delete" {
                skins.deleteSkin(id)
                publishTheme()
            }
        case .removeLanguage, .toggleTranslation, .toggleIgnoredLanguage, .toggleRTL, .setShortcuts, .foldersOpen, .foldersCreate, .foldersLimitReached, .foldersAddRecommended, .foldersMove, .foldersTagsPremium, .foldersAddChats, .foldersShare, .foldersDeleteShared:
            break
        default:
            return false
        }
        return true
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        switch fields {
        case let .pickTheme(id, _):
            selectedTheme = id
            let isDark = id == "nightAccent" || id == "monochromeDark" || id.hasSuffix(".night")
            Screen.theme = isDark ? "Night" : "Day"
            publishTheme()
            loom_host_redraw()
            call.reply(.string("applied"))
            return true
        case let .applyLanguage(code):
            currentLanguage = code
            call.reply(.null)
            return true
        case let .setDataSensitive(on, _):
            let _ = (updateRemoteContentSettingsConfiguration(postbox: account.postbox, network: account.network, sensitiveContentEnabled: on) |> deliverOnMainQueue).start(completed: {
                call.reply(["kind": "done"])
            })
            return true
        default:
            return false
        }
    }

    private func importSkinPanel() {
        let request = PlatformOpenPanelRequest(canChooseDirectories: false, allowsMultipleSelection: false, allowedFileExtensions: ["tgskin"])
        Platform.current.filePanels.open(request, host: .modal) { [weak self] result in
            guard let self, let url = result.value?.first else { return }
            self.skins.importPackage(from: url)
            self.publishTheme()
        }
    }

    private func publishStorage() {
        let photo: Value = ["privateChats": true, "groups": true, "channels": true, "fileSize": .null]
        let video: Value = ["privateChats": true, "groups": true, "channels": true, "fileSize": 10_485_760]
        let file: Value = ["privateChats": false, "groups": false, "channels": false, "fileSize": 1_048_576]
        storage.set([
            "ready": true, "storage": .null, "network": .null, "autoDownload": .bool(autoDownload),
            "photo": photo, "video": video, "file": file, "resetEnabled": .bool(!autoDownload || !autoplayGifs || !autoplayVideos),
            "folder": .string(downloadFolder), "autoplayGifs": .bool(autoplayGifs), "autoplayVideos": .bool(autoplayVideos),
            "proxy": "disabled", "canSensitive": false, "sensitive": false,
        ])
    }

    private func publishTheme() {
        let dark = Screen.theme == "Night"
        let local: Value = [
            "day": ["creator": .null, "id": "day", "parent": "day"],
            "dayClassic": ["creator": .null, "id": "dayClassic", "parent": "dayClassic"],
            "monochrome": ["creator": .null, "id": "monochrome", "parent": "monochrome"],
            "monochromeDark": ["creator": .null, "id": "monochromeDark", "parent": "monochromeDark"],
            "nightAccent": ["creator": .null, "id": "nightAccent", "parent": "nightAccent"],
            "system": ["creator": .null, "id": "system", "parent": "system"],
        ]
        let fallbackPalette = dark ? "nightAccent" : (selectedTheme == "day" ? "day" : "dayClassic")
        let palette: String
        if let active = skins.active, !active.featured.isEmpty {
            palette = "palette.\(active.id).\(dark ? "night" : "day")"
        } else {
            palette = fallbackPalette
        }
        theme.set([
            "ready": true, "dark": .bool(dark), "bubbled": .bool(bubbled), "fontSize": .int(fontSize), "fontFamily": .string(fontFamily),
            "families": ["system", "rounded", "serif", "monospaced"],
            "parent": .string(palette), "activeParent": .string(palette), "paletteName": .string(palette),
            "localThemes": local, "cloudThemes": [], "cloudSettings": [], "presentationTheme": .null, "presentationSettings": .null,
            "activeCloud": .null, "currentAccent": 4280582604, "customAccent": false, "accentBubbles": false,
            "paletteAccents": [
                ["color": 4280582604, "messages": [4292671686, 4292671686]],
                ["color": 4284128809, "messages": [4292671686, 4292671686]],
                ["color": 4294268803, "messages": [4292277759, 4292277759]],
                ["color": 4286472165, "messages": [4294304511, 4294304511]],
                ["color": 4294926249, "messages": [4294964439, 4294964439]],
            ],
            "backdrop": .int(dark ? 4279637526 : 4294967295),
            "background": ["color": .int(dark ? 4279374354 : 4293914611), "kind": "color", "palette": .int(dark ? 4280032284 : 4294967295)],
            "nameColors": .null, "dock": [], "dockSelection": .null, "premium": false, "preview": 1, "skins": true,
            "saturation": 1, "scheduled": false, "systemBased": false, "tint": .null, "triedMonochrome": true,
        ])
    }

    private func languages() -> Signal<Value, NoError> {
        let fallback: [Value] = [
            ["code": "en", "title": "English", "localized": "English"],
            ["code": "ru", "title": "Russian", "localized": "Русский"],
            ["code": "es", "title": "Spanish", "localized": "Español"],
            ["code": "de", "title": "German", "localized": "Deutsch"],
            ["code": "fr", "title": "French", "localized": "Français"],
            ["code": "uk", "title": "Ukrainian", "localized": "Українська"],
            ["code": "uz", "title": "Uzbek", "localized": "Oʻzbek"],
        ]
        let code = currentLanguage.isEmpty ? "en" : currentLanguage
        if sample {
            return .single(["current": .string(code), "baseLanguage": "en", "saved": [], "official": .list(fallback), "translateChats": false, "premium": false, "ignoredCodes": [], "translationLanguages": [], "rightToLeftLanguage": false, "rightToLeftInterface": true])
        }
        return account.postbox.preferencesView(keys: [PreferencesKeys.localizationListState]) |> map { view in
            let state = view.values[PreferencesKeys.localizationListState]?.get(LocalizationListState.self)
            func pack(_ info: LocalizationInfo) -> Value {
                ["code": .string(info.languageCode), "title": .string(info.title), "localized": .string(info.localizedTitle)]
            }
            let official = (state?.availableOfficialLocalizations ?? []).map(pack)
            let saved = (state?.availableSavedLocalizations ?? []).map(pack)
            return [
                "current": .string(code), "baseLanguage": "en", "saved": .list(saved),
                "official": .list(official.isEmpty ? fallback : official),
                "translateChats": false, "premium": false, "ignoredCodes": [], "translationLanguages": [],
                "rightToLeftLanguage": false, "rightToLeftInterface": true,
            ]
        }
    }

    private func stickerPacks(kind: String) -> Signal<Value, NoError> {
        let namespace = kind == "emoji" ? Namespaces.ItemCollection.CloudEmojiPacks : Namespaces.ItemCollection.CloudStickerPacks
        return account.postbox.combinedView(keys: [.itemCollectionInfos(namespaces: [namespace])]) |> map { view in
            guard let infos = view.views[.itemCollectionInfos(namespaces: [namespace])] as? ItemCollectionInfosView else { return .list([]) }
            let packs = (infos.entriesByNamespace[namespace] ?? []).compactMap { entry -> Value? in
                guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                return ["id": .string(String(info.id.id)), "title": .string(info.title), "shortName": .string(info.shortName), "count": .int(Int(info.count)), "thumbnail": ""]
            }
            return .list(packs)
        }
    }

    private func folders() -> Signal<Value, NoError> {
        return combineLatest(engine.peers.updatedChatListFilters(), foldersSidebar.get(), foldersTags.get()) |> map { filters, sidebar, showTags in
            let rows: [Value] = filters.map { filter in
                switch filter {
                case .allChats:
                    return ["id": "-1", "all": true, "title": "All Chats", "entities": [], "icon": "icon.settingsFilters", "iconWidth": 24, "count": 0, "shared": false]
                case let .filter(id, title, _, data):
                    let count = data.includePeers.peers.count
                    return ["id": .string(String(id)), "all": false, "title": .string(title.text), "entities": [], "icon": "icon.settingsFilters", "iconWidth": 24, "count": .int(count), "shared": .bool(data.isShared)]
                }
            }
            return ["ready": true, "sidebar": .bool(sidebar), "showTags": .bool(showTags), "filters": .list(rows), "suggested": []]
        }
    }
}
