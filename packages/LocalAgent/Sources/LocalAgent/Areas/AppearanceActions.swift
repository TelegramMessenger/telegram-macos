import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LocalAgentAppWallpaper: Equatable {
    case themeDefault
    case plain
    case colors([UInt32])
    case cloud(slug: String, colors: [UInt32], intensity: Int32?, blur: Bool)
    case image(Data, blur: Bool)
}

public struct LocalAgentNewTheme: Equatable {
    public let name: String
    public let base: String?
    public let dark: Bool?
    public let accent: UInt32?
    public let bubbles: [UInt32]
    public let tint: String
    public let wallpaper: String
    public let colors: [String: UInt32]
}

public enum LocalAgentAppearanceCommand: Equatable {
    case theme(String)
    case accent(UInt32, bubbles: [UInt32])
    case wallpaper(LocalAgentAppWallpaper)
    case nightTheme(String)
    case createTheme(LocalAgentNewTheme)
    case removeTheme(String)
}

public enum LocalAgentAppearanceOutcome {
    case done([String: Any])
    case failed(String)
}

public protocol LocalAgentAppearanceEnvironment: AnyObject {
    func setEmojiStatus(set: String?, emoji: String?, id: Int64?, hours: Int?) -> Result<[String: Any], LocalAgentActionError>
    func chatThemes(for chat: LocalAgentChat?) -> [String: Any]?
    func setChatTheme(_ chat: LocalAgentChat, emoji: String?) -> String?
    func wallpapers() -> [[String: Any]]?
    func setChatWallpaper(_ chat: LocalAgentChat, slug: String?, colors: [UInt32], forBoth: Bool) -> String?
    func appAppearance() -> [String: Any]?
    func setAppAppearance(mode: String?, fontSize: Int?, bubbles: Bool?) -> String?
    func appLanguage() -> [String: Any]?
    func setAppLanguage(_ code: String) -> String?
    func appearanceCommand(_ command: LocalAgentAppearanceCommand) -> LocalAgentAppearanceOutcome
}

public extension LocalAgentAppearanceEnvironment {
    func appearanceCommand(_ command: LocalAgentAppearanceCommand) -> LocalAgentAppearanceOutcome {
        return .failed(L10n.appearanceActionsAppearanceChangeUnavailable)
    }

    func setEmojiStatus(set: String?, emoji: String?, id: Int64?, hours: Int?) -> Result<[String: Any], LocalAgentActionError> {
        return .failure(.failed("emoji status is not supported here"))
    }

    func chatThemes(for chat: LocalAgentChat?) -> [String: Any]? {
        return nil
    }

    func setChatTheme(_ chat: LocalAgentChat, emoji: String?) -> String? {
        return "chat themes are not supported here"
    }

    func wallpapers() -> [[String: Any]]? {
        return nil
    }

    func setChatWallpaper(_ chat: LocalAgentChat, slug: String?, colors: [UInt32], forBoth: Bool) -> String? {
        return "chat wallpapers are not supported here"
    }

    func appAppearance() -> [String: Any]? {
        return nil
    }

    func setAppAppearance(mode: String?, fontSize: Int?, bubbles: Bool?) -> String? {
        return "changing the app's look is not supported here"
    }

    func appLanguage() -> [String: Any]? {
        return nil
    }

    func setAppLanguage(_ code: String) -> String? {
        return "changing the app's language is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    static func uniqueWallpapers(_ wallpapers: [[String: Any]]) -> [[String: Any]] {
        var seen = Set<String>()
        return wallpapers.filter { wallpaper in
            guard let slug = wallpaper["slug"] as? String else {
                return true
            }
            return seen.insert(slug).inserted
        }
    }

    func performAppearance(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "set_emoji_status":
            let clear = params["clear"] as? Bool ?? false
            let set = params["set"].flatMap { LocalAgentActionDispatcher.stickerSetName($0) }
            let id = (params["id"] as? String).flatMap { Int64($0) } ?? (params["id"] as? NSNumber)?.int64Value
            if params["set"] != nil, set == nil {
                return .failure(.invalid("set is an emoji set's short name or its t.me/addemoji/… link"))
            }
            if !clear, set == nil, id == nil {
                return .failure(.invalid("pass set (an emoji set name or link) or id (a custom emoji id), or clear: true"))
            }
            let hours = params["hours"] as? Int
            if let hours, hours < 1 || hours > 24 * 365 {
                return .failure(.invalid("hours is between 1 and 8760"))
            }
            let emoji = (params["emoji"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return confirmIfNeeded(rule, request(clear ? L10n.appearanceActionsClearEmojiStatus : L10n.appearanceActionsChangeEmojiStatus)).flatMap {
                self.environment.setEmojiStatus(set: clear ? nil : set, emoji: emoji, id: clear ? nil : id, hours: clear ? nil : hours).map { $0 as Any }
            }
        case "chat_themes":
            let target: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : chat(params, permissions: permissions).map { $0 }
            return target.flatMap { chat in
                self.confirmIfNeeded(rule, self.request(L10n.appearanceActionsSeeChatThemes)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let themes = self.environment.chatThemes(for: chat) else {
                        return .failure(.failed(L10n.appearanceActionsThemesLoadFailed))
                    }
                    return .success(themes)
                }
            }
        case "set_chat_theme":
            let clear = params["clear"] as? Bool ?? false
            let emoji = (params["emoji"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard clear || !(emoji ?? "").isEmpty else {
                return .failure(.invalid("pass emoji (a theme from chat_themes) or clear: true"))
            }
            return chat(params, permissions: permissions).flatMap { chat in
                let what = clear ? L10n.appearanceActionsRemoveTheme : L10n.appearanceActionsSetTheme(emoji ?? "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.appearanceActionsChangeChatTheme, text: L10n.appearanceActionsChatThemeConfirmation(what, chat.title), actionTitle: L10n.appearanceActionsChange)).flatMap {
                    self.environment.setChatTheme(chat, emoji: clear ? nil : emoji).map { .failure(.failed($0)) } ?? .success(["chat": chat.json, "theme": clear ? NSNull() : emoji as Any])
                }
            }
        case "wallpapers":
            return confirmIfNeeded(rule, request(L10n.appearanceActionsSeeWallpapers)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let loaded = self.environment.wallpapers() else {
                    return .failure(.failed(L10n.appearanceActionsWallpapersLoadFailed))
                }
                let wallpapers = LocalAgentActionDispatcher.uniqueWallpapers(loaded)
                return .success(["wallpapers": wallpapers, "count": wallpapers.count])
            }
        case "set_chat_wallpaper":
            let clear = params["clear"] as? Bool ?? false
            let slug = LocalAgentActionDispatcher.wallpaperSlug(params["slug"])
            guard let colors = LocalAgentActionDispatcher.colors(params["colors"] ?? params["color"]) else {
                return .failure(.invalid("colors is one to four hex colors like \"#1E88E5\" or \"#1E88E5,#43A047\""))
            }
            if params["slug"] != nil, slug == nil {
                return .failure(.invalid("slug is a wallpaper slug from wallpapers or a t.me/bg/… link"))
            }
            guard clear || slug != nil || !colors.isEmpty else {
                return .failure(.invalid("pass slug (from wallpapers), colors, or clear: true"))
            }
            let forBoth = params["for_both"] as? Bool ?? false
            return chat(params, permissions: permissions).flatMap { chat in
                let what = clear ? L10n.appearanceActionsRemoveWallpaper : L10n.appearanceActionsChangeWallpaperFor(forBoth ? L10n.appearanceActionsForBoth : "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.appearanceActionsChangeWallpaper, text: L10n.appearanceActionsWallpaperConfirmation(what, chat.title), actionTitle: L10n.appearanceActionsChange)).flatMap {
                    self.environment.setChatWallpaper(chat, slug: clear ? nil : slug, colors: clear ? [] : colors, forBoth: forBoth).map { .failure(.failed($0)) } ?? .success(["chat": chat.json, "wallpaper": clear ? "none" : slug ?? colors.map { String(format: "#%06X", $0) }.joined(separator: ",")])
                }
            }
        case "app_appearance":
            return confirmIfNeeded(rule, request(L10n.appearanceActionsSeeAppearance)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let appearance = self.environment.appAppearance() else {
                    return .failure(.failed(L10n.appearanceActionsAppearanceUnavailable))
                }
                return .success(appearance)
            }
        case "set_app_appearance":
            let mode = (params["mode"] as? String)?.lowercased()
            let fontSize = LocalAgentActionDispatcher.optionalInt(params["font_size"])
            let bubbles = params["bubbles"] as? Bool
            let accent = LocalAgentActionDispatcher.optionalInt(params["accent"])
            let nightFrom = LocalAgentActionDispatcher.optionalInt(params["night_from"])
            let nightTo = LocalAgentActionDispatcher.optionalInt(params["night_to"])
            let extras: [LocalAgentAppearanceCommand]
            switch LocalAgentActionDispatcher.appearanceCommands(params) {
            case let .failure(error):
                return .failure(error)
            case let .success(commands):
                extras = commands
            }
            if mode != nil, extras.contains(where: { if case .theme = $0 { return true }; return false }) {
                return .failure(.invalid("theme already picks a day or night look; leave out mode"))
            }
            if let mode, !["day", "night", "system"].contains(mode) {
                return .failure(.invalid("mode is day, night or system"))
            }
            if let fontSize, !(11 ... 18).contains(fontSize) {
                return .failure(.invalid("font_size is between 11 and 18"))
            }
            if let accent, accent < 0 {
                return .failure(.invalid("accent is an index from app_appearance's accents"))
            }
            if (nightFrom == nil) != (nightTo == nil) {
                return .failure(.invalid("pass night_from and night_to together, as hours 0 to 23"))
            }
            if let nightFrom, let nightTo {
                guard (0 ... 23).contains(nightFrom), (0 ... 23).contains(nightTo), nightFrom != nightTo else {
                    return .failure(.invalid("night_from and night_to are different hours from 0 to 23"))
                }
                if mode != nil {
                    return .failure(.invalid("night_from and night_to switch to the scheduled mode; leave out mode"))
                }
            }
            if accent != nil, extras.contains(where: { if case .accent = $0 { return true }; return false }) {
                return .failure(.invalid("pass accent (an index) or accent_color, not both"))
            }
            guard mode != nil || fontSize != nil || bubbles != nil || accent != nil || nightFrom != nil || !extras.isEmpty else {
                return .failure(.invalid("pass theme, mode, font_size, bubbles, accent, accent_color, wallpaper, wallpaper_colors, night_theme or night_from and night_to"))
            }
            return confirmIfNeeded(rule, request(L10n.appearanceActionsChangeAppearance)).flatMap { () -> Result<Any, LocalAgentActionError> in
                var notes: [String: Any] = [:]
                let run: (LocalAgentAppearanceCommand) -> LocalAgentActionError? = { command in
                    switch self.environment.appearanceCommand(command) {
                    case let .failed(problem):
                        return .failed(problem)
                    case let .done(values):
                        notes.merge(values) { _, new in new }
                        return nil
                    }
                }
                for command in extras {
                    if case .theme = command, let error = run(command) {
                        return .failure(error)
                    }
                }
                if mode != nil || fontSize != nil || bubbles != nil, let problem = self.environment.setAppAppearance(mode: mode, fontSize: fontSize, bubbles: bubbles) {
                    return .failure(.failed(problem))
                }
                if let accent, let problem = self.environment.setAppAccent(accent) {
                    return .failure(.failed(problem))
                }
                for command in extras {
                    if case .theme = command {
                        continue
                    }
                    if let error = run(command) {
                        return .failure(error)
                    }
                }
                if let nightFrom, let nightTo, let problem = self.environment.setNightSchedule(from: nightFrom, to: nightTo) {
                    return .failure(.failed(problem))
                }
                var result = self.environment.appAppearance() ?? ["changed": true]
                result.merge(notes) { current, _ in current }
                return .success(result)
            }
        case "create_app_theme":
            let name = (params["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard (1 ... 64).contains(name.count) else {
                return .failure(.invalid("name is 1 to 64 characters"))
            }
            let base = (params["base"] as? String).map { LocalAgentActionDispatcher.appThemeId($0) }
            if let base, !LocalAgentActionDispatcher.appLocalThemes.contains(base) {
                return .failure(.invalid("base is one of \(LocalAgentActionDispatcher.appLocalThemes.joined(separator: ", "))"))
            }
            guard let accentColors = LocalAgentActionDispatcher.colors(params["accent_color"]), accentColors.count <= 1 else {
                return .failure(.invalid("accent_color is one hex color like \"#8E44AD\""))
            }
            guard let bubbleColors = LocalAgentActionDispatcher.colors(params["bubble_colors"]) else {
                return .failure(.invalid("bubble_colors is one to four hex colors like \"#8E44AD,#C0392B\""))
            }
            if !bubbleColors.isEmpty, accentColors.isEmpty {
                return .failure(.invalid("bubble_colors goes with accent_color"))
            }
            guard let colors = LocalAgentActionDispatcher.themeColors(params["colors"]) else {
                return .failure(.invalid("colors is {name: hex}, e.g. {\"background\": \"#1C1B22\", \"text\": \"#ECEAF4\"}"))
            }
            let tint = (params["tint"] as? String)?.lowercased() ?? "soft"
            guard ["neutral", "soft", "rich"].contains(tint) else {
                return .failure(.invalid("tint is neutral, soft or rich"))
            }
            let wallpaper = (params["wallpaper"] as? String)?.lowercased() ?? "auto"
            guard ["auto", "gradient", "keep", "none"].contains(wallpaper) else {
                return .failure(.invalid("wallpaper is auto, gradient, keep or none"))
            }
            if params["dark"] != nil, !(params["dark"] is Bool) {
                return .failure(.invalid("dark is true or false"))
            }
            let theme = LocalAgentNewTheme(name: name, base: base, dark: params["dark"] as? Bool, accent: accentColors.first, bubbles: bubbleColors, tint: tint, wallpaper: wallpaper, colors: colors)
            return confirmIfNeeded(rule, request(L10n.appearanceActionsChangeAppearance)).flatMap { () -> Result<Any, LocalAgentActionError> in
                switch self.environment.appearanceCommand(.createTheme(theme)) {
                case let .failed(problem):
                    return .failure(.failed(problem))
                case let .done(values):
                    return .success(values)
                }
            }
        case "remove_app_theme":
            guard let raw = (params["theme"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return .failure(.invalid("theme is a cloud theme id from app_appearance or its t.me/addtheme/… link"))
            }
            if LocalAgentActionDispatcher.appLocalThemes.contains(LocalAgentActionDispatcher.appThemeId(raw)) {
                return .failure(.invalid("built-in themes can't be removed"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.appearanceConfirmRemoveTitle, text: L10n.appearanceConfirmRemoveText + "\n\n" + raw, actionTitle: L10n.appearanceConfirmRemoveOK)).flatMap { () -> Result<Any, LocalAgentActionError> in
                switch self.environment.appearanceCommand(.removeTheme(raw)) {
                case let .failed(problem):
                    return .failure(.failed(problem))
                case let .done(values):
                    return .success(values)
                }
            }
        case "app_language":
            return confirmIfNeeded(rule, request(L10n.appearanceActionsSeeLanguage)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let language = self.environment.appLanguage() else {
                    return .failure(.failed(L10n.appearanceActionsLanguagesLoadFailed))
                }
                return .success(language)
            }
        case "set_app_language":
            guard let code = LocalAgentActionDispatcher.string(params["language"])?.lowercased() else {
                return .failure(.invalid("language is a language code from app_language, e.g. en, ru, es"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.appearanceActionsChangeLanguage, text: L10n.appearanceActionsLanguageConfirmation(code), actionTitle: L10n.appearanceActionsSwitch)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let problem = self.environment.setAppLanguage(code) {
                    return .failure(.failed(problem))
                }
                return .success(self.environment.appLanguage() ?? ["language": code])
            }
        default:
            return nil
        }
    }

    static let appLocalThemes = ["classic", "day", "night", "system", "dictator", "dictator_dark"]
    static let appNightThemes = ["night", "system", "dictator_dark"]

    static func appThemeId(_ value: String) -> String {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = text.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        switch key {
        case "day_classic", "dayclassic":
            return "classic"
        case "night_accent", "nightaccent", "tinted":
            return "night"
        case "monochrome":
            return "dictator"
        case "monochrome_dark", "monochromedark":
            return "dictator_dark"
        default:
            return appLocalThemes.contains(key) ? key : text
        }
    }

    static func themeColors(_ value: Any?) -> [String: UInt32]? {
        guard let value else {
            return [:]
        }
        guard let object = value as? [String: Any], object.count <= 200 else {
            return nil
        }
        var result: [String: UInt32] = [:]
        for (key, raw) in object {
            guard key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }), let list = colors(raw), list.count == 1 else {
                return nil
            }
            result[key] = list[0]
        }
        return result
    }

    static func wallpaperColorLink(_ value: String) -> [UInt32]? {
        guard let slug = wallpaperSlug(value) else {
            return nil
        }
        let parts = slug.split(whereSeparator: { $0 == "-" || $0 == "~" }).map(String.init)
        guard (1 ... 4).contains(parts.count), parts.allSatisfy({ $0.count == 6 && UInt32($0, radix: 16) != nil }) else {
            return nil
        }
        return parts.compactMap { UInt32($0, radix: 16) }
    }

    static func appearanceCommands(_ params: [String: Any]) -> Result<[LocalAgentAppearanceCommand], LocalAgentActionError> {
        var commands: [LocalAgentAppearanceCommand] = []
        if let raw = params["theme"] {
            guard let text = raw as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(.invalid("theme is a theme id from app_appearance's themes or a t.me/addtheme/… link"))
            }
            commands.append(.theme(appThemeId(text)))
        }
        guard let accentColors = colors(params["accent_color"]), accentColors.count <= 1 else {
            return .failure(.invalid("accent_color is one hex color like \"#8E44AD\""))
        }
        guard let bubbleColors = colors(params["bubble_colors"]) else {
            return .failure(.invalid("bubble_colors is one to four hex colors like \"#8E44AD,#C0392B\""))
        }
        if !bubbleColors.isEmpty, accentColors.isEmpty {
            return .failure(.invalid("bubble_colors goes with accent_color"))
        }
        if let accent = accentColors.first {
            commands.append(.accent(accent, bubbles: bubbleColors))
        }
        guard let wallpaperColors = colors(params["wallpaper_colors"]) else {
            return .failure(.invalid("wallpaper_colors is one to four hex colors like \"#1E88E5,#43A047\""))
        }
        let intensity = LocalAgentActionDispatcher.optionalInt(params["wallpaper_intensity"])
        if let intensity, !(0 ... 100).contains(intensity) {
            return .failure(.invalid("wallpaper_intensity is between 0 and 100"))
        }
        let blur = params["wallpaper_blur"] as? Bool ?? false
        if params["data"] != nil || params["path"] != nil {
            guard params["wallpaper"] == nil, wallpaperColors.isEmpty else {
                return .failure(.invalid("pass path (an image) or wallpaper and wallpaper_colors, not both"))
            }
            guard let data = LocalAgentFileTransfer.bytes(params["data"]), !data.isEmpty else {
                return .failure(.invalid("the image is missing or empty; pass path to a JPEG or PNG in your VM"))
            }
            guard data.count < 10 * 1024 * 1024 else {
                return .failure(.invalid("the image is at most 10 MB"))
            }
            guard LocalAgentFile.kind(for: LocalAgentActionDispatcher.fileName(params["name"] ?? params["path"])) == .photo else {
                return .failure(.invalid("the wallpaper image is a JPEG or PNG"))
            }
            commands.append(.wallpaper(.image(data, blur: blur)))
        } else if let raw = params["wallpaper"] {
            guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return .failure(.invalid("wallpaper is a slug or t.me/bg/… link from wallpapers, \"default\" or \"none\""))
            }
            switch text.lowercased() {
            case "default", "theme":
                commands.append(.wallpaper(.themeDefault))
            case "none", "plain":
                commands.append(.wallpaper(.plain))
            default:
                if let linked = wallpaperColorLink(text) {
                    commands.append(.wallpaper(.colors(wallpaperColors.isEmpty ? linked : wallpaperColors)))
                } else if let slug = wallpaperSlug(text) {
                    commands.append(.wallpaper(.cloud(slug: slug, colors: wallpaperColors, intensity: intensity.map(Int32.init), blur: blur)))
                } else {
                    return .failure(.invalid("wallpaper is a slug or t.me/bg/… link from wallpapers, \"default\" or \"none\""))
                }
            }
        } else if !wallpaperColors.isEmpty {
            commands.append(.wallpaper(.colors(wallpaperColors)))
        } else if intensity != nil || params["wallpaper_blur"] != nil {
            return .failure(.invalid("wallpaper_intensity and wallpaper_blur go with wallpaper"))
        }
        if let raw = params["night_theme"] {
            let id = (raw as? String).map(appThemeId) ?? ""
            guard appNightThemes.contains(id) else {
                return .failure(.invalid("night_theme is one of \(appNightThemes.joined(separator: ", "))"))
            }
            commands.append(.nightTheme(id))
        }
        return .success(commands)
    }

    static func wallpaperSlug(_ value: Any?) -> String? {
        var raw = (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "t.me/", "telegram.me/", "bg/"] where raw.lowercased().hasPrefix(prefix) {
            raw = String(raw.dropFirst(prefix.count))
        }
        raw = raw.split(separator: "?").first.map(String.init) ?? ""
        guard (1 ... 128).contains(raw.count), raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else {
            return nil
        }
        return raw
    }

    static func colors(_ value: Any?) -> [UInt32]? {
        let parts: [String]
        if let list = value as? [String] {
            parts = list
        } else if let text = value as? String {
            parts = text.split(separator: ",").map(String.init)
        } else if value == nil {
            return []
        } else {
            return nil
        }
        let colors = parts.compactMap { part -> UInt32? in
            let hex = part.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
            return hex.count == 6 ? UInt32(hex, radix: 16) : nil
        }
        guard colors.count == parts.count, colors.count <= 4 else {
            return nil
        }
        return colors
    }
}

extension TelegramAgentEnvironment {
    func setEmojiStatus(set: String?, emoji: String?, id: Int64?, hours: Int?) -> Result<[String: Any], LocalAgentActionError> {
        var file: TelegramMediaFile?
        if let id {
            guard let found = wait(context.engine.stickers.resolveInlineStickers(fileIds: [id]), timeout: 20)?[id] else {
                return .failure(.failed(L10n.appearanceActionsCustomEmojiMissing(Int(id))))
            }
            file = found
        } else if let set {
            let loaded = context.engine.stickers.loadedStickerPack(reference: .name(set), forceActualized: false) |> filter { pack in
                if case .fetching = pack {
                    return false
                }
                return true
            }
            guard let pack = wait(loaded, timeout: 20) else {
                return .failure(.failed(L10n.appearanceActionsEmojiSetLoadFailed))
            }
            guard case let .result(_, items, _) = pack, !items.isEmpty else {
                return .failure(.failed(L10n.appearanceActionsEmojiSetMissing(set)))
            }
            let files = items.map { $0.file._parse() }
            let alt: (TelegramMediaFile) -> String? = { file in
                for attribute in file.attributes {
                    if case let .CustomEmoji(_, _, alt, _) = attribute {
                        return alt
                    }
                }
                return nil
            }
            guard files.contains(where: { alt($0) != nil }) else {
                return .failure(.failed(L10n.appearanceActionsStickerSetNotEmoji(set)))
            }
            if let emoji {
                guard let match = files.first(where: { alt($0) == emoji }) else {
                    return .failure(.failed(L10n.appearanceActionsEmojiNotInSet(set, emoji, files.compactMap(alt).prefix(40).joined())))
                }
                file = match
            } else {
                file = files.first
            }
        }
        let until = file == nil ? nil : hours.map { Int32(Date().timeIntervalSince1970) + Int32($0 * 3600) }
        switch finish(context.engine.accountData.setEmojiStatusWithResult(file: file, expirationDate: until), timeout: 20) {
        case .none:
            return .failure(.failed("changing the emoji status timed out"))
        case .some(.some):
            return .failure(.failed(L10n.appearanceActionsEmojiStatusPremiumRequired))
        case .some(.none):
            guard let file else {
                return .success(["cleared": true])
            }
            var result: [String: Any] = ["id": String(file.fileId.id)]
            for attribute in file.attributes {
                if case let .CustomEmoji(_, _, alt, _) = attribute {
                    result["emoji"] = alt
                }
            }
            if let until {
                result["until"] = Int(until)
            }
            return .success(result)
        }
    }

    func chatThemes(for chat: LocalAgentChat?) -> [String: Any]? {
        guard let themes = wait(context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager), timeout: 20) else {
            return nil
        }
        var result: [String: Any] = ["themes": themes.compactMap(\.emoticon)]
        if let chat, let peerId = peerId(chat) {
            let cached = wait(context.account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) }).flatMap { $0 }
            var theme: ChatTheme?
            var wallpaper: TelegramWallpaper?
            if let cached = cached as? CachedUserData {
                theme = cached.chatTheme
                wallpaper = cached.wallpaper
            } else if let cached = cached as? CachedChannelData {
                theme = cached.chatTheme
                wallpaper = cached.wallpaper
            } else if let cached = cached as? CachedGroupData {
                theme = cached.chatTheme
            }
            switch theme {
            case let .emoticon(emoticon):
                result["current_theme"] = emoticon
            case let .gift(gift, _):
                result["current_theme"] = "gift \(gift)"
            case .none:
                result["current_theme"] = NSNull()
            }
            result["current_wallpaper"] = wallpaper.map(describe) ?? NSNull()
        }
        return result
    }

    func setChatTheme(_ chat: LocalAgentChat, emoji: String?) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        if let emoji {
            let themes = wait(context.engine.themes.getChatThemes(accountManager: context.sharedContext.accountManager), timeout: 20) ?? []
            guard themes.contains(where: { $0.emoticon == emoji }) else {
                return L10n.appearanceActionsChatThemeMissing(emoji, themes.compactMap(\.emoticon).joined(separator: " "))
            }
        }
        return finish(context.engine.themes.setChatTheme(peerId: peerId, chatTheme: emoji.map { .emoticon($0) }), timeout: 20) == nil ? "changing the theme timed out" : nil
    }

    func wallpapers() -> [[String: Any]]? {
        return wait(context.engine.themes.wallpapers(forceUpdate: true), timeout: 20)?.compactMap { wallpaper in
            guard case let .file(file) = wallpaper, !file.slug.isEmpty else {
                return nil
            }
            return ["slug": file.slug, "dark": file.isDark, "pattern": file.isPattern, "link": "https://t.me/bg/\(file.slug)"]
        }
    }

    func setChatWallpaper(_ chat: LocalAgentChat, slug: String?, colors: [UInt32], forBoth: Bool) -> String? {
        guard let peerId = peerId(chat) else {
            return "unknown chat"
        }
        var wallpaper: TelegramWallpaper?
        if let slug {
            let found = wait(context.engine.themes.wallpapers(forceUpdate: true), timeout: 20)?.first { wallpaper in
                if case let .file(file) = wallpaper {
                    return file.slug == slug
                }
                return false
            }
            guard let found else {
                return L10n.appearanceActionsWallpaperMissing(slug)
            }
            wallpaper = found
        } else if colors.count == 1 {
            wallpaper = .color(colors[0])
        } else if colors.count > 1 {
            wallpaper = .gradient(.init(id: nil, colors: colors, settings: WallpaperSettings(colors: colors)))
        }
        switch finish(context.engine.themes.setChatWallpaper(peerId: peerId, wallpaper: wallpaper, forBoth: forBoth), timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some(.flood)):
            return L10n.appearanceActionsWallpaperChangeWait
        case .some(.some):
            return L10n.appearanceActionsWallpaperBoostsRequired
        case .none:
            return "changing the wallpaper timed out"
        }
    }

    private func describe(_ wallpaper: TelegramWallpaper) -> String {
        switch wallpaper {
        case let .file(file):
            return file.slug.isEmpty ? (file.settings.emoticon ?? "custom") : file.slug
        case let .color(color):
            return String(format: "#%06X", color)
        case let .gradient(gradient):
            return gradient.colors.map { String(format: "#%06X", $0) }.joined(separator: ",")
        case let .emoticon(emoticon):
            return emoticon
        default:
            return "custom"
        }
    }

    func appearanceCommand(_ command: LocalAgentAppearanceCommand) -> LocalAgentAppearanceOutcome {
        guard let hook = LocalAgentHooks.shared?.appearanceCommand else {
            return .failed(L10n.appearanceActionsAppearanceChangeUnavailable)
        }
        let timeout: Double
        if case .createTheme = command {
            timeout = 180
        } else {
            timeout = 90
        }
        return wait(hook(context, command) |> take(1), timeout: timeout) ?? .failed(L10n.appearanceActionsChangeFailed)
    }

    func appAppearance() -> [String: Any]? {
        guard let hook = LocalAgentHooks.shared?.appAppearance else {
            return nil
        }
        return wait(hook(context), timeout: 10)
    }

    func setAppAppearance(mode: String?, fontSize: Int?, bubbles: Bool?) -> String? {
        guard let hook = LocalAgentHooks.shared?.setAppAppearance else {
            return L10n.appearanceActionsAppearanceChangeUnavailable
        }
        return wait(hook(context, mode, fontSize, bubbles), timeout: 10) == nil ? L10n.appearanceActionsChangeFailed : nil
    }

    func appLanguage() -> [String: Any]? {
        let current = wait(context.sharedContext.accountManager.transaction { $0.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) })
        let listed = wait(context.account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.localizationListState)?.get(LocalizationListState.self) })
        _ = wait(context.engine.localization.synchronizedLocalizationListState() |> map { _ in () } |> then(.single(())), timeout: 10)
        let list = wait(context.account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.localizationListState)?.get(LocalizationListState.self) }).flatMap { $0 } ?? listed.flatMap { $0 }
        let code = current.flatMap { $0 }?.primaryComponent.languageCode ?? "en"
        let languages = (list?.availableOfficialLocalizations ?? []).map { ["code": $0.languageCode, "title": $0.title, "native": $0.localizedTitle] }
        guard !languages.isEmpty || current != nil else {
            return nil
        }
        return ["language": code, "title": current.flatMap { $0 }?.primaryComponent.localizedName ?? "English", "available": languages]
    }

    func setAppLanguage(_ code: String) -> String? {
        if let list = appLanguage()?["available"] as? [[String: String]], !list.isEmpty, !list.contains(where: { $0["code"] == code }) {
            return L10n.appearanceActionsOfficialLanguageMissing(code)
        }
        let signal = context.engine.localization.downloadAndApplyLocalization(accountManager: context.sharedContext.accountManager, languageCode: code) |> map { _ in true } |> `catch` { _ in Signal<Bool, NoError>.single(false) } |> then(.single(true)) |> take(1)
        return wait(signal, timeout: 30) == true ? nil : L10n.appearanceActionsLanguageDownloadFailed
    }
}
