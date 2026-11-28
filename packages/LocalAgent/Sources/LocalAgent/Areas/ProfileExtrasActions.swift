import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentProfileExtrasEnvironment: AnyObject {
    func mainProfileTab(of chat: LocalAgentChat?) -> String??
    func setMainProfileTab(of chat: LocalAgentChat?, tab: String) -> String?
    func suggestBirthday(to chat: LocalAgentChat, day: Int32, month: Int32, year: Int32?) -> String?
    func contactBirthdays() -> [LocalAgentBirthday]?
    func canEditFactChecks() -> Bool
    func setFactCheck(_ messageId: Int32, in chat: LocalAgentChat, text: String?) -> String?
    func reportAntiSpamMistake(_ messageId: Int32, in chat: LocalAgentChat) -> String?
    func revenue(of chat: LocalAgentChat?, ton: Bool) -> [String: Any]??
}

public extension LocalAgentProfileExtrasEnvironment {
    func mainProfileTab(of chat: LocalAgentChat?) -> String?? {
        return nil
    }

    func setMainProfileTab(of chat: LocalAgentChat?, tab: String) -> String? {
        return "profile tabs are not supported here"
    }

    func suggestBirthday(to chat: LocalAgentChat, day: Int32, month: Int32, year: Int32?) -> String? {
        return "birthday suggestions are not supported here"
    }

    func contactBirthdays() -> [LocalAgentBirthday]? {
        return nil
    }

    func canEditFactChecks() -> Bool {
        return false
    }

    func setFactCheck(_ messageId: Int32, in chat: LocalAgentChat, text: String?) -> String? {
        return "fact checks are not supported here"
    }

    func reportAntiSpamMistake(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        return "anti-spam reports are not supported here"
    }

    func revenue(of chat: LocalAgentChat?, ton: Bool) -> [String: Any]?? {
        return nil
    }
}

let localAgentProfileTabs = ["posts", "gifts", "media", "files", "links", "music", "voice", "gifs"]

public struct LocalAgentBirthday {
    public let chat: LocalAgentChat
    public let day: Int
    public let month: Int
    public let year: Int?

    public init(chat: LocalAgentChat, day: Int, month: Int, year: Int?) {
        self.chat = chat
        self.day = day
        self.month = month
        self.year = year
    }

    func next(after now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: today)
        for year in thisYear ... thisYear + 4 {
            if let date = calendar.date(from: DateComponents(year: year, month: month, day: day)), calendar.component(.day, from: date) == day, date >= today {
                return date
            }
        }
        return nil
    }

    static func upcoming(_ birthdays: [LocalAgentBirthday], from now: Date, days: Int, calendar: Calendar = .current) -> [[String: Any]] {
        let today = calendar.startOfDay(for: now)
        return birthdays.compactMap { birthday -> (Int, [String: Any])? in
            guard let next = birthday.next(after: now, calendar: calendar), let away = calendar.dateComponents([.day], from: today, to: next).day, away <= days else {
                return nil
            }
            var entry: [String: Any] = ["chat": birthday.chat.json, "date": String(format: "%02d-%02d", birthday.month, birthday.day), "in_days": away]
            if away == 0 {
                entry["today"] = true
            }
            if let year = birthday.year {
                entry["turns"] = calendar.component(.year, from: next) - year
            }
            return (away, entry)
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

extension LocalAgentActionDispatcher {
    func performProfileExtras(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "contact_birthdays":
            let days = LocalAgentActionDispatcher.int(params["days"], default: 30, range: 0 ... 366)
            return confirmIfNeeded(rule, request(L10n.profileExtrasActionsSeeYourContactsBirthdays)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let birthdays = self.environment.contactBirthdays() else {
                    return .failure(.failed(L10n.profileExtrasActionsBirthdaysLoadFailed))
                }
                let visible = birthdays.filter { !permissions.isBlocked($0.chat) }
                return .success(["birthdays": LocalAgentBirthday.upcoming(visible, from: Date(), days: days), "days": days])
            }
        case "main_profile_tab":
            let target: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : administeredChat(params, permissions: permissions).map { Optional($0) }
            return target.flatMap { chat -> Result<Any, LocalAgentActionError> in
                let who: Any = chat.map { $0.json as Any } ?? "me"
                let whose = chat.map { "“\($0.title)”" } ?? "your profile"
                guard let current = self.environment.mainProfileTab(of: chat) else {
                    return .failure(.failed(L10n.profileExtrasActionsProfileLoadFailed))
                }
                guard let raw = LocalAgentActionDispatcher.string(params["tab"])?.lowercased() else {
                    return .success(["chat": who, "tab": (current ?? "default") as Any, "tabs": localAgentProfileTabs])
                }
                guard localAgentProfileTabs.contains(raw) else {
                    return .failure(.invalid("tab is one of: " + localAgentProfileTabs.joined(separator: ", ")))
                }
                guard raw != current else {
                    return .success(["chat": who, "tab": raw, "changed": false])
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.profileExtrasActionsChangeTheFirstTab, text: L10n.profileExtrasActionsChangeFirstTabInfo(whose, raw), actionTitle: L10n.profileExtrasActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.setMainProfileTab(of: chat, tab: raw) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": who, "tab": raw, "changed": true])
                }
            }
        case "suggest_birthday":
            return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
                guard chat.kind == .user else {
                    return .failure(.invalid("birthdays are suggested to people, not to groups, channels or bots"))
                }
                guard let day = LocalAgentActionDispatcher.optionalInt(params["day"]), let month = LocalAgentActionDispatcher.optionalInt(params["month"]), (1...12).contains(month), (1...31).contains(day) else {
                    return .failure(.invalid("pass day (1-31) and month (1-12), and year if known"))
                }
                let year = LocalAgentActionDispatcher.optionalInt(params["year"])
                if let year, !(1900...Calendar.current.component(.year, from: Date())).contains(year) {
                    return .failure(.invalid("year is between 1900 and this year"))
                }
                var components = DateComponents()
                components.year = year ?? 2000
                components.month = month
                components.day = day
                guard components.isValidDate(in: Calendar(identifier: .gregorian)) else {
                    return .failure(.invalid("\(day).\(month) isn't a real date"))
                }
                let date = "\(day).\(month)" + (year.map { ".\($0)" } ?? "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.profileExtrasActionsSuggestABirthday, text: L10n.profileExtrasActionsSuggestBirthdayInfo(date, chat.title), actionTitle: L10n.profileExtrasActionsSuggest)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.suggestBirthday(to: chat, day: Int32(day), month: Int32(month), year: year.map(Int32.init)) {
                        return .failure(.failed(error))
                    }
                    return .success(["chat": chat.json, "suggested": date])
                }
            }
        case "fact_check":
            guard environment.canEditFactChecks() else {
                return .failure(.failed(L10n.profileExtrasActionsOfficialFactCheckersOnly))
            }
            return chat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                    let remove = params["delete"] as? Bool ?? false
                    let text = LocalAgentActionDispatcher.string(params["text"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard remove || !text.isEmpty else {
                        return .failure(.invalid("pass text for the fact check, or delete: true"))
                    }
                    let confirmation = LocalAgentConfirmation(title: remove ? L10n.profileExtrasActionsRemoveFactCheck : L10n.profileExtrasActionsAddFactCheck, text: remove ? L10n.profileExtrasActionsRemoveFactCheckInfo(Int(id), chat.title) : L10n.profileExtrasActionsAddFactCheckInfo(Int(id), chat.title, text), actionTitle: remove ? L10n.profileExtrasActionsRemove : L10n.profileExtrasActionsAdd)
                    return self.confirmIfNeeded(rule, confirmation).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.setFactCheck(id, in: chat, text: remove ? nil : text) {
                            return .failure(.failed(error))
                        }
                        return .success(["chat": chat.json, "message_id": Int(id), "fact_check": remove ? "removed" : text])
                    }
                }
            }
        case "antispam_mistake":
            return administeredChat(params, permissions: permissions).flatMap { chat in
                self.messageId(params).flatMap { id -> Result<Any, LocalAgentActionError> in
                    self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.profileExtrasActionsReportAntiSpamMistake, text: L10n.profileExtrasActionsReportAntiSpamInfo(Int(id), chat.title), actionTitle: L10n.profileExtrasActionsReport)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        if let error = self.environment.reportAntiSpamMistake(id, in: chat) {
                            return .failure(.failed(error))
                        }
                        return .success(["chat": chat.json, "message_id": Int(id), "reported": true])
                    }
                }
            }
        case "revenue":
            let target: Result<LocalAgentEarningsOwner?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : earningsOwner(params, permissions: permissions)
            return target.flatMap { owner -> Result<Any, LocalAgentActionError> in
                let chat = owner?.chat
                let whose = chat.map { "“\($0.title)”" } ?? "your account"
                return self.confirmIfNeeded(rule, self.request(L10n.profileExtrasActionsSeeWhatEarned(whose))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    var result: [String: Any] = ["chat": chat.map { $0.json as Any } ?? "me"]
                    var loaded = false
                    for ton in [false, true] where owner.map({ ton ? $0.access.ton : $0.access.stars }) ?? true {
                        guard let found = self.environment.revenue(of: chat, ton: ton) else {
                            continue
                        }
                        loaded = true
                        if let found {
                            result[ton ? "ton" : "stars"] = found
                        }
                    }
                    guard loaded else {
                        return .failure(.failed(L10n.profileExtrasActionsEarningsLoadFailed))
                    }
                    result["note"] = result.count == 1 ? L10n.profileExtrasActionsNoEarnings(whose) : L10n.profileExtrasActionsWithdrawalsNote
                    return .success(result)
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func profileTabName(_ tab: TelegramProfileTab) -> String {
        switch tab {
        case .files:
            return "files"
        case .gifs:
            return "gifs"
        case .gifts:
            return "gifts"
        case .links:
            return "links"
        case .media:
            return "media"
        case .music:
            return "music"
        case .posts:
            return "posts"
        case .voice:
            return "voice"
        }
    }

    func mainProfileTab(of chat: LocalAgentChat?) -> String?? {
        let peerId = chat.flatMap { self.peerId($0) } ?? context.peerId
        _ = wait(context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId) |> take(1), timeout: 10)
        guard let cached = wait(context.account.postbox.transaction { $0.getPeerCachedData(peerId: peerId) }) else {
            return nil
        }
        if let user = cached as? CachedUserData {
            return .some(user.mainProfileTab.map(profileTabName))
        }
        if let channel = cached as? CachedChannelData {
            return .some(channel.mainProfileTab.map(profileTabName))
        }
        return nil
    }

    func setMainProfileTab(of chat: LocalAgentChat?, tab: String) -> String? {
        let peerId = chat.flatMap { self.peerId($0) } ?? context.peerId
        let all: [TelegramProfileTab] = [.files, .gifs, .gifts, .links, .media, .music, .posts, .voice]
        guard let value = all.first(where: { profileTabName($0) == tab }) else {
            return L10n.profileExtrasActionsUnknownTab(tab)
        }
        switch finish(context.engine.peers.setMainProfileTab(peerId: peerId, tab: value), timeout: 15) {
        case .some:
            return nil
        case .none:
            return L10n.profileExtrasActionsRequestTimedOut
        }
    }

    func contactBirthdays() -> [LocalAgentBirthday]? {
        guard let birthdays = wait(context.account.stateManager.contactBirthdays |> take(1), timeout: 10) else {
            return nil
        }
        let peers = wait(context.account.postbox.transaction { transaction -> [(Peer, TelegramBirthday)] in
            birthdays.compactMap { id, birthday in self.agentCanSee(id) ? transaction.getPeer(id).map { ($0, birthday) } : nil }
        }) ?? []
        let unread = unreadCounts(peers.map { $0.0.id })
        return peers.map { peer, birthday in
            LocalAgentBirthday(chat: self.chat(from: peer, unread: unread[peer.id] ?? 0), day: Int(birthday.day), month: Int(birthday.month), year: birthday.year.map(Int.init))
        }
    }

    func suggestBirthday(to chat: LocalAgentChat, day: Int32, month: Int32, year: Int32?) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.profileExtrasActionsChatUnavailable
        }
        switch finish(context.engine.peers.suggestBirthday(peerId: peerId, birthday: TelegramBirthday(day: day, month: month, year: year)), timeout: 15) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.profileExtrasActionsSuggestionFailed
        case .none:
            return L10n.profileExtrasActionsRequestTimedOut
        }
    }

    func canEditFactChecks() -> Bool {
        return context.appConfiguration.getBoolValue("can_edit_factcheck", orElse: false)
    }

    func setFactCheck(_ messageId: Int32, in chat: LocalAgentChat, text: String?) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.profileExtrasActionsChatUnavailable
        }
        let id = self.messageId(messageId, in: peerId)
        let signal = text.map { context.engine.messages.editMessageFactCheck(messageId: id, text: $0, entities: []) } ?? context.engine.messages.deleteMessageFactCheck(messageId: id)
        return finish(signal, timeout: 15) == nil ? L10n.profileExtrasActionsRequestTimedOut : nil
    }

    func reportAntiSpamMistake(_ messageId: Int32, in chat: LocalAgentChat) -> String? {
        guard let peerId = peerId(chat) else {
            return L10n.profileExtrasActionsChatUnavailable
        }
        switch wait(context.engine.peers.reportAntiSpamFalsePositive(peerId: peerId, messageId: self.messageId(messageId, in: peerId)) |> take(1), timeout: 15) {
        case .some(true):
            return nil
        case .some(false):
            return L10n.profileExtrasActionsAntiSpamReportFailed
        case .none:
            return L10n.profileExtrasActionsRequestTimedOut
        }
    }

    func revenue(of chat: LocalAgentChat?, ton: Bool) -> [String: Any]?? {
        let peerId = chat.flatMap { self.peerId($0) } ?? context.peerId
        guard let stats = makeOnMain({ StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: ton) }) else {
            return nil
        }
        guard let state = wait(stats.state |> filter { $0.stats != nil } |> take(1), timeout: 12) else {
            withExtendedLifetime(stats) {}
            return .some(nil)
        }
        withExtendedLifetime(stats) {}
        guard let balances = state.stats?.balances else {
            return .some(nil)
        }
        func shown(_ value: CurrencyAmount) -> Double {
            return ton ? Double(value.amount.value) / 1_000_000_000 : Double(value.amount.value) + Double(value.amount.nanos) / 1_000_000_000
        }
        var object: [String: Any] = ["balance": shown(balances.currentBalance), "available": shown(balances.availableBalance), "total_earned": shown(balances.overallRevenue), "withdrawals": balances.withdrawEnabled ? "on" : "off"]
        if let rate = state.stats?.usdRate, rate > 0 {
            object["usd_rate"] = rate
        }
        if let next = balances.nextWithdrawalTimestamp {
            object["next_withdrawal"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(next)))
        }
        return .some(object)
    }
}
