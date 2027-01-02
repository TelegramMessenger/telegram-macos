import Foundation
import LoomApp

public enum LoomPrelude {
    public static let telegram: String = {
        LoomTelegramModules.register()
        return expand(load())
    }()

    public static let skinDocs = LoomTelegramResources.markdown("skins")
    public static let docs = LoomTelegramResources.markdown("prelude")
    public static let sourceURL = LoomTelegramResources.source.appendingPathComponent("prelude.loom")
    public static let repositoryPath = "packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom"
    public static let familiesRepositoryPath = "packages/LoomTelegram/Sources/LoomTelegram/Resources/families"

    public static let tokenDefaults = ["pageInset": 20, "rowInset": 14, "headerInset": 34, "sectionGap": 20, "listRowHeight": 40, "cardCornerRadius": 20,
                                       "pickerRowHeight": 42, "pickerRowPhoto": 32, "pickerRowInset": 10, "menuIconGap": 6, "menuReaderPhoto": 18, "menuReadersPhoto": 18, "menuReadersStep": 16, "tooltipPadH": 12, "tooltipPadV": 6,
                                       "profileCardWidth": 674, "profileCardRadius": 26]

    public static func token(_ name: String, in tokens: [String: Int]) -> Int? {
        guard let value = tokenDefaults[name] else { return tokens[name] }
        let density = min(125, max(80, tokens["density"] ?? 100))
        return tokens[name] ?? (value * density + 50) / 100
    }

    public static func styled(tokens: [String: Int]) -> String {
        var text = telegram
        let fixed = ["tooltipGap": 4, "tooltipEdge": 10, "modalHeaderHeight": 56, "alertShowsAppName": 1, "modalFooterHeight": 60, "alertWidth": 280, "alertOptionsWidth": 350, "profileValueLeading": 14, "profileValueSize": 0, "profileColoredBody": 1, "profileCompactHeader": 0, "profileAvatarSize": 120, "profileMediaList": 0, "viewerArrowReach": 80, "viewerThumbWidth": 40, "viewerThumbGap": 4, "viewerThumbRoom": 4, "fileRowPhoto": 40, "fileRowGap": 10, "fileRowTop": 12, "fileRowBottom": 12, "fileRowTitleTop": 2, "memberRowHeight": 64, "memberPhoto": 51, "memberRowInset": 20, "memberRowGap": 16, "memberHeaderHeight": 62, "memberHeaderIcon": 35, "profileFieldLayout": 0, "profileGiftGlass": 1, "walletCardFlight": 0, "walletCardInset": 0, "walletCardFold": 0, "walletActionInset": 0, "walletRowInset": 14, "walletRowAvatar": 40, "walletRowText": 13, "walletRowGap": 2, "chatThemePanelHeight": 230, "chatThemePreviewWidth": 70, "chatThemePreviewHeight": 80, "themePreviewHeight": 55, "similarChannelsLayout": 0, "giftDetailWidth": 0, "modalCloseTrailing": 0, "toastMeasureInWindow": 0, "chatStackBack": 0, "messageMenuLayout": 0, "compactPlayer": 0, "storyFilesFirst": 0, "chatDateCalendar": 0, "datePillFullWidth": 0, "messageShareAlways": 0, "folderSettingsLayout": 0, "proxySettingsLayout": 0, "languagePackLayout": 0, "accountInfoLayout": 0, "dataStorageLayout": 0, "notificationSettingsLayout": 0, "mediaSendDialog": 0, "storyStripTitleSize": 10, "storyStripPhoto": 44, "storyStripCompactPhoto": 20, "storyStripStep": 12, "storyStripGap": 0, "storyStripLeading": 0, "storyStripPhotoTop": 3, "storyStripTitleTop": 54, "emojiCellWidth": 40, "emojiCellHeight": 34, "emojiGridInset": 10, "stickerCellSize": 0, "pickerHeadingHeight": 0, "pickerSearchHeight": 30, "pickerSearchTop": 8, "pickerSearchBottom": 8, "pickerTabWidth": 36, "pickerTabsInset": 4, "pickerMoreHeight": 0, "fileRowDate": 0, "suggestionsLayout": 0, "pickerLayout": 0, "callWindowLayout": 0, "authLayout": 0]
        for (name, value) in tokenDefaults.merging(fixed, uniquingKeysWith: { _, rhs in rhs }) {
            guard let adjusted = token(name, in: tokens), adjusted != value else { continue }
            text = text.replacingOccurrences(of: "let \(name) = \(value)\n", with: "let \(name) = \(adjusted)\n")
        }
        if let infoInset = tokens["infoInset"] { text = text.replacingOccurrences(of: "let infoInset = pageInset\n", with: "let infoInset = \(infoInset)\n") }
        return text
    }

    static func load() -> String {
        var urls = LoomTelegramResources.candidates("prelude", "loom")
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["LOOM_PRELUDE_PATH"] { urls.insert(URL(fileURLWithPath: path), at: 0) }
        #endif
        for url in urls {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                return assemble(LoomTelegramResources.normalized(text), families: url.deletingLastPathComponent().appendingPathComponent("families", isDirectory: true))
            }
        }
        return ""
    }

    public static func assemble(_ core: String, families folder: URL?) -> String {
        // Expand host-side placeholders before parsing the prelude bundle. The live
        // checkout path parses this string during assembly, so delaying expansion
        // leaves {{barFadeColors}} and {{barFadeStops}} as invalid identifiers.
        let core = expand(LoomTelegramResources.normalized(core))
        guard LoomPreludeBundle(core) == nil, let folder else { return core }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "loom" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let families = files.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map {
                LoomPreludeBundle.Family(name: url.deletingPathExtension().lastPathComponent, text: LoomTelegramResources.normalized($0))
            }
        }
        guard !families.isEmpty else { return core }
        return LoomPreludeBundle(core: core, families: families + [.init(name: "contracts", text: LoomSkinContracts.forwarding)]).text
    }

    public static func expand(_ text: String) -> String {
        let source = text.hasSuffix("\n") ? String(text.dropLast()) : text
        return source.replacingOccurrences(of: "{{barFadeColors}}", with: barFadeColors, options: .literal)
            .replacingOccurrences(of: "{{barFadeStops}}", with: barFadeStops, options: .literal)
    }

    static let barFadeSolid = 0.4
    static let barFadeAlphas: [Double] = (0...32).map { i -> Double in
        let t = Double(i) / 32
        return 0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10))
    }
    static let barFadeColors: String = "[" + ([0.6] + barFadeAlphas).map { "color(.background, opacity: \($0))" }.joined(separator: ", ") + "]"
    static let barFadeStops = "[0.0, " + (0...32).map { String(barFadeSolid + (1 - barFadeSolid) * Double($0) / 32) }.joined(separator: ", ") + "]"
}

public enum LoomSkinPolicy {
    private static let protected = [
        "webapp.terms_header", "peer.permission_rights", "channel.admin", "community.admins.rights",
        "chat.delete_group_messages", "boost.reassign", "calls.joinvoicechat", "settings.developer", "report.", "main.update",
        "auth.", "passcode.", "proxy.", "recovery.", "passkeys.", "input.password", "peerinfo.secretkey", "chat.security",
        "account.verifyage", "hiddenchats.phrase", "peerinfo.agentprovider.key", "sessions.", "settings.cancelreset",
        "settings.phone.", "settings.lockdown", "settings.logout", "export.account", "chat.export",
        "payments.", "payment.", "wallet.", "ton.", "monetization.", "stars.", "premium.gifting", "premium.boarding",
        "boost.giveaway", "chat.dice.stake", "media.paidprice", "stories.live.starmessage",
        "privacy.", "invite.privacy", "settings.privacy", "settings.security", "settings.sessions", "settings.twostep",
        "settings.autoremove", "settings.chatautodelete", "settings.blocked", "peer.blocklist", "stories.privacy",
        "webapp.emojistatus_permission", "webapp.transferdata", "webapp.sharemessage", "premium.status",
        "settings.passcode", "settings.skins", "settings.appearance", "settings.appupdate", "plugin.", "alerts.", "modal.chrome",
        "developer.workspace", "settings.aitools", "developer.loomconsent", "ai.shortcut.", "ai.access", "ai.settings", "ai.connect", "ai.agent.edit", "ai.agent.instructions"
    ]

    private static let protectedIDs = LoomScreenIDMemo { id in protected.contains(where: id.hasPrefix) }

    public static func isProtected(_ id: String) -> Bool { protectedIDs(id) }
}

public final class LoomScreenIDMemo {
    public static let capacity = 4096
    private let check: (String) -> Bool
    private let lock = NSLock()
    private var answers: [String: Bool] = [:]
    private var evaluations = 0

    public init(_ check: @escaping (String) -> Bool) { self.check = check }

    var checks: Int {
        lock.lock()
        defer { lock.unlock() }
        return evaluations
    }

    public func callAsFunction(_ id: String) -> Bool {
        lock.lock()
        let known = answers[id]
        lock.unlock()
        if let known { return known }
        let answer = check(id)
        lock.lock()
        if answers.count >= Self.capacity { answers.removeAll(keepingCapacity: true) }
        answers[id] = answer
        evaluations += 1
        lock.unlock()
        return answer
    }
}
