import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentAffiliateProgram: Equatable {
    public let bot: LocalAgentChat
    public let commissionPermille: Int32
    public let durationMonths: Int32?
    public let link: String?
    public let joined: Int64?
    public let earned: Int64?
    public let dailyRevenuePerUser: Double?

    public init(bot: LocalAgentChat, commissionPermille: Int32, durationMonths: Int32?, link: String? = nil, joined: Int64? = nil, earned: Int64? = nil, dailyRevenuePerUser: Double? = nil) {
        self.bot = bot
        self.commissionPermille = commissionPermille
        self.durationMonths = durationMonths
        self.link = link
        self.joined = joined
        self.earned = earned
        self.dailyRevenuePerUser = dailyRevenuePerUser
    }

    var json: [String: Any] {
        var object: [String: Any] = ["bot": bot.json, "commission": String(format: "%g%%", Double(commissionPermille) / 10), "duration": durationMonths.map { "\($0) months" } ?? "lifetime"]
        if let link {
            object["link"] = link
        }
        if let joined {
            object["joined_by_link"] = Int(joined)
        }
        if let earned {
            object["earned_stars"] = Int(earned)
        }
        if let dailyRevenuePerUser {
            object["daily_stars_per_user"] = dailyRevenuePerUser
        }
        return object
    }
}

public protocol LocalAgentAffiliateEnvironment: AnyObject {
    func affiliatePrograms(for owner: LocalAgentChat?, suggested: Bool, sort: String) -> [LocalAgentAffiliateProgram]?
    func joinAffiliateProgram(for owner: LocalAgentChat?, bot: LocalAgentChat) -> Result<LocalAgentAffiliateProgram, LocalAgentActionError>
    func leaveAffiliateProgram(for owner: LocalAgentChat?, link: String) -> String?
}

public extension LocalAgentAffiliateEnvironment {
    func affiliatePrograms(for owner: LocalAgentChat?, suggested: Bool, sort: String) -> [LocalAgentAffiliateProgram]? {
        return nil
    }

    func joinAffiliateProgram(for owner: LocalAgentChat?, bot: LocalAgentChat) -> Result<LocalAgentAffiliateProgram, LocalAgentActionError> {
        return .failure(.failed("affiliate programs are not supported here"))
    }

    func leaveAffiliateProgram(for owner: LocalAgentChat?, link: String) -> String? {
        return "affiliate programs are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performAffiliate(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "affiliate_programs" else {
            return nil
        }
        let operation = LocalAgentActionDispatcher.string(params["action"])?.lowercased() ?? "joined"
        guard ["joined", "suggested", "join", "leave"].contains(operation) else {
            return .failure(.invalid("action is joined, suggested, join or leave"))
        }
        let sort = LocalAgentActionDispatcher.string(params["sort"])?.lowercased() ?? "profitability"
        guard ["date", "profitability", "revenue"].contains(sort) else {
            return .failure(.invalid("sort is date, profitability or revenue"))
        }
        let target: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : administeredChat(params, permissions: permissions).map { Optional($0) }
        return target.flatMap { owner -> Result<Any, LocalAgentActionError> in
            let who: Any = owner.map { $0.json as Any } ?? "me"
            let whose = owner.map { "“\($0.title)”" } ?? "you"
            switch operation {
            case "joined", "suggested":
                let suggested = operation == "suggested"
                return self.confirmIfNeeded(rule, self.request(suggested ? L10n.affiliateActionsSeeSuggested(whose) : L10n.affiliateActionsSeeJoined(whose))).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let programs = self.environment.affiliatePrograms(for: owner, suggested: suggested, sort: sort) else {
                        return .failure(.failed(L10n.affiliateActionsProgramsLoadFailed))
                    }
                    let note = suggested ? L10n.affiliateActionsSuggestedProgramsNote : (programs.isEmpty ? L10n.affiliateActionsNoProgramsNote : L10n.affiliateActionsJoinedProgramsNote)
                    let limit = LocalAgentActionDispatcher.int(params["limit"], default: 20, range: 1...100)
                    let shown = programs.filter { !permissions.isBlocked($0.bot) }
                    return .success(["owner": who, "programs": shown.prefix(limit).map(\.json), "total": shown.count, "note": note])
                }
            case "join":
                return self.chat(params, key: "bot", permissions: permissions).flatMap { bot -> Result<Any, LocalAgentActionError> in
                    guard bot.kind == .bot else {
                        return .failure(.invalid("bot is a bot with an affiliate program; action suggested lists them"))
                    }
                    return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.affiliateActionsJoinProgram, text: L10n.affiliateActionsJoinConfirmation(whose, bot.title), actionTitle: L10n.affiliateActionsJoin)).flatMap { () -> Result<Any, LocalAgentActionError> in
                        self.environment.joinAffiliateProgram(for: owner, bot: bot).map { ["owner": who, "program": $0.json] as [String: Any] }
                    }
                }
            default:
                guard let joined = self.environment.affiliatePrograms(for: owner, suggested: false, sort: sort) else {
                    return .failure(.failed(L10n.affiliateActionsProgramsLoadFailed))
                }
                let wanted = LocalAgentActionDispatcher.string(params["link"]) ?? LocalAgentActionDispatcher.string(params["bot"]).map { "\($0)".lowercased() }
                guard let wanted, let program = joined.first(where: { $0.link == wanted || $0.bot.id == wanted || $0.bot.title.lowercased() == wanted || $0.bot.username.map { "@" + $0.lowercased() } == wanted || $0.bot.username?.lowercased() == wanted }), let link = program.link else {
                    return .failure(.invalid("pass bot or link of a joined program: " + joined.map(\.bot.title).joined(separator: ", ")))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.affiliateActionsLeaveProgram, text: L10n.affiliateActionsLeaveConfirmation(whose, program.bot.title), actionTitle: L10n.affiliateActionsLeave)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.leaveAffiliateProgram(for: owner, link: link) {
                        return .failure(.failed(error))
                    }
                    return .success(["owner": who, "left": program.bot.json])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    private func affiliateOwner(_ owner: LocalAgentChat?) -> PeerId? {
        return owner.map { self.peerId($0) } ?? context.peerId
    }

    func affiliatePrograms(for owner: LocalAgentChat?, suggested: Bool, sort: String) -> [LocalAgentAffiliateProgram]? {
        guard let peerId = affiliateOwner(owner) else {
            return nil
        }
        if suggested {
            let mode: EngineSuggestedStarRefBotsContext.SortMode = sort == "date" ? .date : (sort == "revenue" ? .revenue : .profitability)
            guard let list = makeOnMain({ context.engine.peers.suggestedStarRefBots(id: peerId, sortMode: mode) }) else {
                return nil
            }
            let state = wait(list.state |> filter { $0.isLoaded } |> take(1) |> map { state -> EngineSuggestedStarRefBotsContext.State in
                _ = list
                return state
            }, timeout: 20)
            return state?.items.map { item in
                LocalAgentAffiliateProgram(bot: self.chat(from: item.peer._asPeer(), unread: nil), commissionPermille: item.program.commissionPermille, durationMonths: item.program.durationMonths, dailyRevenuePerUser: item.program.dailyRevenuePerUser.map { Double($0.value) + Double($0.nanos) / 1_000_000_000 })
            }
        }
        guard let list = makeOnMain({ context.engine.peers.connectedStarRefBots(id: peerId) }) else {
            return nil
        }
        let state = wait(list.state |> filter { $0.isLoaded } |> take(1) |> map { state -> EngineConnectedStarRefBotsContext.State in
            _ = list
            return state
        }, timeout: 20)
        return state?.items.map { item in
            LocalAgentAffiliateProgram(bot: self.chat(from: item.peer._asPeer(), unread: nil), commissionPermille: item.commissionPermille, durationMonths: item.durationMonths, link: item.url, joined: item.participants, earned: item.revenue)
        }
    }

    func joinAffiliateProgram(for owner: LocalAgentChat?, bot: LocalAgentChat) -> Result<LocalAgentAffiliateProgram, LocalAgentActionError> {
        guard let peerId = affiliateOwner(owner), let botId = self.peerId(bot) else {
            return .failure(.failed(L10n.affiliateActionsChatUnavailable))
        }
        var joined: EngineConnectedStarRefBotsContext.Item?
        let signal = context.engine.peers.connectStarRefBot(id: peerId, botId: botId) |> map { item -> Void in
            joined = item
        }
        switch finish(signal, timeout: 20) {
        case .some(.none):
            guard let item = joined else {
                return .failure(.failed(L10n.affiliateActionsLinkMissing))
            }
            return .success(LocalAgentAffiliateProgram(bot: bot, commissionPermille: item.commissionPermille, durationMonths: item.durationMonths, link: item.url, joined: item.participants, earned: item.revenue))
        case .some(.some):
            return .failure(.failed(L10n.affiliateActionsProgramUnavailable(bot.title)))
        case .none:
            return .failure(.failed(L10n.affiliateActionsRequestTimedOut))
        }
    }

    func leaveAffiliateProgram(for owner: LocalAgentChat?, link: String) -> String? {
        guard let peerId = affiliateOwner(owner) else {
            return L10n.affiliateActionsChatUnavailable
        }
        guard let list = makeOnMain({ context.engine.peers.connectedStarRefBots(id: peerId) }) else {
            return LocalAgentActionError.passcodeLocked.text
        }
        guard wait(list.state |> filter { $0.isLoaded } |> take(1), timeout: 20) != nil else {
            return L10n.affiliateActionsRequestTimedOut
        }
        onMain { list.remove(url: link) }
        Thread.sleep(forTimeInterval: 1.5)
        let remaining = affiliatePrograms(for: owner, suggested: false, sort: "date")
        return remaining?.contains(where: { $0.link == link }) == true ? L10n.affiliateActionsRemovalPending : nil
    }
}
