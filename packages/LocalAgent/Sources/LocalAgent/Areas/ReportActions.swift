import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LocalAgentReportSubject: Equatable {
    case chat(LocalAgentChat)
    case messages(LocalAgentChat, [Int32])
    case stories(LocalAgentChat, [Int32])

    var chat: LocalAgentChat {
        switch self {
        case let .chat(chat), let .messages(chat, _), let .stories(chat, _):
            return chat
        }
    }

    var describe: String {
        switch self {
        case let .chat(chat):
            return "“\(chat.title)”"
        case let .messages(chat, ids):
            return (ids.count == 1 ? "a message" : "\(ids.count) messages") + " in “\(chat.title)”"
        case let .stories(chat, ids):
            return (ids.count == 1 ? "a story" : "\(ids.count) stories") + " of \(chat.title)"
        }
    }
}

public enum LocalAgentReportStep: Equatable {
    case options(title: String, options: [(text: String, option: Data)])
    case comment(optional: Bool, option: Data)
    case reported

    public static func == (lhs: LocalAgentReportStep, rhs: LocalAgentReportStep) -> Bool {
        switch (lhs, rhs) {
        case let (.options(lt, lo), .options(rt, ro)):
            return lt == rt && lo.map(\.text) == ro.map(\.text) && lo.map(\.option) == ro.map(\.option)
        case let (.comment(lo, ld), .comment(ro, rd)):
            return lo == ro && ld == rd
        case (.reported, .reported):
            return true
        default:
            return false
        }
    }
}

public protocol LocalAgentReportEnvironment: AnyObject {
    func report(_ subject: LocalAgentReportSubject, option: Data?, comment: String?) -> Result<LocalAgentReportStep, LocalAgentActionError>
}

public extension LocalAgentReportEnvironment {
    func report(_ subject: LocalAgentReportSubject, option: Data?, comment: String?) -> Result<LocalAgentReportStep, LocalAgentActionError> {
        return .failure(.failed("reporting is not supported here"))
    }
}

extension LocalAgentActionDispatcher {
    private func reportSubject(_ params: [String: Any], permissions: LocalAgentPermissions) -> Result<LocalAgentReportSubject, LocalAgentActionError> {
        return chat(params, permissions: permissions).flatMap { chat in
            let messages = (params["message_ids"] as? [Any] ?? params["message_id"].map { [$0] } ?? []).compactMap { LocalAgentActionDispatcher.optionalInt($0) }.filter { $0 > 0 && $0 <= Int(Int32.max) }.map(Int32.init)
            let stories = (params["story_ids"] as? [Any] ?? params["story_id"].map { [$0] } ?? []).compactMap { LocalAgentActionDispatcher.optionalInt($0) }.filter { $0 > 0 && $0 <= Int(Int32.max) }.map(Int32.init)
            if !messages.isEmpty && !stories.isEmpty {
                return .failure(.invalid("report messages or stories, not both"))
            }
            if messages.count > 100 || stories.count > 100 {
                return .failure(.invalid("at most 100 at once"))
            }
            if !messages.isEmpty {
                return .success(.messages(chat, messages))
            }
            if !stories.isEmpty {
                return .success(.stories(chat, stories))
            }
            return .success(.chat(chat))
        }
    }

    private func reportOptions(_ title: String, _ options: [(text: String, option: Data)]) -> [String: Any] {
        return ["title": title, "reasons": options.map(\.text)]
    }

    func performReport(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "report" else {
            return nil
        }
        return reportSubject(params, permissions: permissions).flatMap { subject -> Result<Any, LocalAgentActionError> in
            let reasons: [String]
            if let list = params["reasons"] as? [Any] {
                reasons = list.map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            } else if let reason = LocalAgentActionDispatcher.string(params["reason"]), !reason.isEmpty {
                reasons = [reason]
            } else {
                reasons = []
            }
            let comment = LocalAgentActionDispatcher.string(params["comment"]).flatMap { $0.isEmpty ? nil : String($0.prefix(512)) }
            var base: [String: Any] = ["chat": subject.chat.json]
            if case let .messages(_, ids) = subject {
                base["message_ids"] = ids
            }
            if case let .stories(_, ids) = subject {
                base["story_ids"] = ids
            }
            switch self.environment.report(subject, option: nil, comment: nil) {
            case let .failure(error):
                return .failure(error)
            case .success(.reported):
                return .failure(.failed("Telegram didn't offer report reasons."))
            case .success(.comment):
                return .failure(.failed("Telegram didn't offer report reasons."))
            case let .success(.options(title, options)):
                guard !reasons.isEmpty else {
                    return .success(base.merging(self.reportOptions(title, options)) { $1 }.merging(["reported": false, "note": "Nothing was sent. Call report again with reasons: the chosen reason, then each follow-up reason Telegram asks for, in order."]) { $1 })
                }
                let path = reasons.joined(separator: " → ")
                let text = L10n.reportActionsReportInfo(subject.describe, path, comment.map { L10n.reportActionsComment($0) } ?? "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.reportActionsReport, text: text, actionTitle: L10n.reportActionsReportAction)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    var step = LocalAgentReportStep.options(title: title, options: options)
                    var chosen: [String] = []
                    for reason in reasons {
                        guard case let .options(title, options) = step else {
                            break
                        }
                        let index = Int(reason).map { $0 - 1 }
                        guard let match = options.first(where: { $0.text.lowercased() == reason.lowercased() }) ?? index.flatMap({ options.indices.contains($0) ? options[$0] : nil }) ?? options.first(where: { $0.text.lowercased().contains(reason.lowercased()) }) else {
                            return .success(base.merging(self.reportOptions(title, options)) { $1 }.merging(["reported": false, "chosen": chosen, "note": "“\(reason)” isn't one of the reasons; pick one of these."]) { $1 })
                        }
                        chosen.append(match.text)
                        switch self.environment.report(subject, option: match.option, comment: nil) {
                        case let .failure(error):
                            return .failure(error)
                        case let .success(next):
                            step = next
                        }
                    }
                    if case let .comment(optional, option) = step {
                        guard comment != nil || optional else {
                            return .success(base.merging(["reported": false, "chosen": chosen, "needs_comment": true, "note": "Telegram needs a comment for this reason; call report again with the same reasons and a comment."]) { $1 })
                        }
                        switch self.environment.report(subject, option: option, comment: comment ?? "") {
                        case let .failure(error):
                            return .failure(error)
                        case let .success(next):
                            step = next
                        }
                    }
                    switch step {
                    case .reported:
                        return .success(base.merging(["reported": true, "reasons": chosen]) { $1 })
                    case let .options(title, options):
                        return .success(base.merging(self.reportOptions(title, options)) { $1 }.merging(["reported": false, "chosen": chosen, "note": "Telegram asks for one more reason; call report again with these reasons plus one of the new ones."]) { $1 })
                    case .comment:
                        return .failure(.failed(L10n.reportActionsReportFailed))
                    }
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func report(_ subject: LocalAgentReportSubject, option: Data?, comment: String?) -> Result<LocalAgentReportStep, LocalAgentActionError> {
        guard let peerId = peerId(subject.chat) else {
            return .failure(.failed(L10n.reportActionsChatUnavailable))
        }
        let content: ReportContentSubject
        switch subject {
        case .chat:
            content = .peer(peerId)
        case let .messages(_, ids):
            content = .messages(ids.map { messageId($0, in: peerId) })
        case let .stories(_, ids):
            content = .stories(peerId, ids)
        }
        var failure: ReportContentError?
        let signal = context.engine.messages.reportContent(subject: content, option: option, message: comment) |> map(Optional.init) |> `catch` { error -> Signal<ReportContentResult?, NoError> in
            failure = error
            return .single(nil)
        }
        guard let result = wait(signal, timeout: 20) else {
            return .failure(.failed(L10n.reportActionsRequestTimedOut))
        }
        switch result {
        case let .some(.options(title, options)):
            return .success(.options(title: title, options: options.map { ($0.text, $0.option) }))
        case let .some(.addComment(optional, option)):
            return .success(.comment(optional: optional, option: option))
        case .some(.reported):
            return .success(.reported)
        case .none:
            if case .messageIdRequired = failure {
                return .failure(.invalid(L10n.reportActionsMessageIdsRequired))
            }
            return .failure(.failed(L10n.reportActionsReportFailed))
        }
    }
}
