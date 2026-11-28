import Foundation

extension ToolCatalog {
    public static let gmail = ToolService(id: "gmail", instructions: "The user's Gmail through their Google sign-in in Dictator (the keys stay on the Mac). Use these tools for anything about their email. If they say Gmail isn't connected, ask them to press Sign in with Google in Dictator → Plugins → Gmail.", unavailable: "Gmail isn't connected with Sign in with Google. Ask the user to connect it in Dictator → Plugins → Gmail.", timeout: 400, parallelTools: ["search", "read"], tools: [
        tool("search", "Find emails with Gmail search syntax (from:anna newer_than:7d is:unread subject:invoice has:attachment). Returns id, thread_id, from, to, subject, date, snippet and unread for each, newest first.",
             ["query": ["type": "string", "description": "Gmail search query; empty lists the latest mail."], "limit": ["type": "integer", "description": "How many, 1-25 (default 10)."]]),
        tool("read", "Read one email (id from search) or a whole conversation (thread: true with a thread_id) as plain text, with its attachments listed by name and size.",
             ["id": ["type": "string", "description": "Message id, or thread id when thread is true."], "thread": ["type": "boolean", "description": "Read the whole conversation."]], required: ["id"]),
        tool("draft", "Create or update a Gmail draft the user can review and send from Gmail. reply_to (a message id) makes it a reply in that conversation with the right subject and recipients.",
             ["to": ["type": "string", "description": "Recipients, comma separated. Optional for a reply."], "cc": ["type": "string"], "subject": ["type": "string", "description": "Optional for a reply."], "body": ["type": "string", "description": "Plain text body."], "reply_to": ["type": "string", "description": "Message id this answers."], "draft_id": ["type": "string", "description": "Update this draft instead of creating one."]], required: ["body"]),
        tool("send", "Send an email or a reply. The user sees the recipients, subject and text on the Mac and must allow it; if they don't, nothing is sent. Show the user a draft in the chat first and get their yes.",
             ["to": ["type": "string", "description": "Recipients, comma separated. Optional for a reply."], "cc": ["type": "string"], "bcc": ["type": "string"], "subject": ["type": "string", "description": "Optional for a reply."], "body": ["type": "string", "description": "Plain text body."], "reply_to": ["type": "string", "description": "Message id this answers."]], required: ["body"]),
        tool("modify", "Change emails: mark read or unread, archive or move back to the inbox, star, add or remove labels (names or ids), or move to trash (the user is asked first).",
             ["id": ["type": "string", "description": "Message id from search."], "action": ["type": "string", "enum": ["read", "unread", "archive", "inbox", "star", "unstar", "trash"]], "add_labels": ["type": "array", "items": ["type": "string"]], "remove_labels": ["type": "array", "items": ["type": "string"]]], required: ["id"])
    ])
}

final class GmailToolHandler: ToolHandler {
    private let account: GoogleAccount?
    private let api: GmailAPI
    private let confirm: (MacConfirmation) -> Bool
    private let journal: Journal

    init(account: GoogleAccount?, api: GmailAPI, journal: Journal, confirm: @escaping (MacConfirmation) -> Bool) {
        self.account = account
        self.api = api
        self.journal = journal
        self.confirm = confirm
    }

    static func addresses(_ value: String) -> [String] {
        return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func preview(_ message: GmailMIME.Message) -> String {
        var lines = ["To: " + message.to.joined(separator: ", ")]
        if !message.cc.isEmpty {
            lines.append("Cc: " + message.cc.joined(separator: ", "))
        }
        if !message.bcc.isEmpty {
            lines.append("Bcc: " + message.bcc.joined(separator: ", "))
        }
        lines.append("Subject: " + message.subject)
        let body = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("")
        lines.append(body.count > 600 ? String(body.prefix(600)) + "…" : body)
        return lines.joined(separator: "\n")
    }

    private func compose(_ arguments: ToolArguments) -> Result<(message: GmailMIME.Message, threadId: String?), HarnessFailure> {
        var message = GmailMIME.Message(from: account?.credentials?.email, to: GmailToolHandler.addresses(arguments.string("to")), cc: GmailToolHandler.addresses(arguments.string("cc")), bcc: GmailToolHandler.addresses(arguments.string("bcc")), subject: arguments.trimmed("subject"), body: arguments.string("body"))
        var threadId: String?
        let replyTo = arguments.trimmed("reply_to")
        if !replyTo.isEmpty {
            switch api.replyContext(to: replyTo) {
            case let .failure(error):
                return .failure(error)
            case let .success(context):
                threadId = context.threadId
                message.inReplyTo = context.messageId.isEmpty ? nil : context.messageId
                message.references = context.references
                if message.subject.isEmpty {
                    message.subject = GmailMIME.replySubject(context.subject)
                }
                if message.to.isEmpty {
                    message.to = GmailToolHandler.addresses(context.replyTo)
                }
            }
        }
        guard !message.to.isEmpty else {
            return .failure(HarnessFailure("say who it goes to (to), or reply_to a message"))
        }
        return .success((message, threadId))
    }

    private func labelIds(_ names: [String]) -> Result<[String], HarnessFailure> {
        let system: Set<String> = ["INBOX", "UNREAD", "STARRED", "IMPORTANT", "SPAM", "TRASH", "SENT", "DRAFT"]
        let wanted = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard wanted.contains(where: { !system.contains($0.uppercased()) && !$0.hasPrefix("Label_") }) else {
            return .success(wanted.map { system.contains($0.uppercased()) ? $0.uppercased() : $0 })
        }
        return api.labels().flatMap { labels in
            var ids: [String] = []
            for name in wanted {
                if system.contains(name.uppercased()) {
                    ids.append(name.uppercased())
                } else if let label = labels.first(where: { $0["id"] == name || $0["name"]?.lowercased() == name.lowercased() }), let id = label["id"] {
                    ids.append(id)
                } else {
                    return .failure(HarnessFailure("no Gmail label named \(name)"))
                }
            }
            return .success(ids)
        }
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        switch tool {
        case "search":
            return .from(api.search(query: arguments.trimmed("query"), limit: arguments.int("limit") ?? 10)) { ["messages": $0] }
        case "read":
            let id = arguments.trimmed("id")
            guard !id.isEmpty else {
                return .fail("id is required")
            }
            return .from(api.read(id: id, thread: arguments.bool("thread") ?? false)) { $0 }
        case "draft":
            return .from(compose(arguments).flatMap { composed in
                self.api.saveDraft(composed.message, threadId: composed.threadId, draftId: arguments.optionalString("draft_id").flatMap { $0.isEmpty ? nil : $0 })
            }) { $0 }
        case "send":
            switch compose(arguments) {
            case let .failure(error):
                return .fail(error.message)
            case let .success(composed):
                guard confirm(MacConfirmation(script: "gmail-send", title: CoreL10n.tr("gmailTools.send.this.email.from.gmail"), text: GmailToolHandler.preview(composed.message))) else { //TODOLANG
                    journal.log("gmail", "the user didn't allow sending an email")
                    return .fail("The user didn't allow sending this email. Nothing was sent.")
                }
                journal.log("gmail", "sending an email to \(composed.message.to.count + composed.message.cc.count + composed.message.bcc.count) recipient(s)")
                return .from(api.send(composed.message, threadId: composed.threadId)) { $0 }
            }
        case "modify":
            let id = arguments.trimmed("id")
            guard !id.isEmpty else {
                return .fail("id is required")
            }
            let action = arguments.trimmed("action")
            if action == "trash" {
                guard confirm(MacConfirmation(script: "gmail-trash", title: CoreL10n.tr("gmailTools.move.this.email.to.the.trash"), text: CoreL10n.tr("gmailTools.the.agent.wants.to.move.a.gmail.message"))) else { //TODOLANG
                    return .fail("The user didn't allow moving it to the trash.")
                }
                return .from(api.trash(id: id)) { $0 }
            }
            var add = arguments["add_labels"] as? [String] ?? []
            var remove = arguments["remove_labels"] as? [String] ?? []
            switch action {
            case "read": remove.append("UNREAD")
            case "unread": add.append("UNREAD")
            case "archive": remove.append("INBOX")
            case "inbox": add.append("INBOX")
            case "star": add.append("STARRED")
            case "unstar": remove.append("STARRED")
            case "": break
            default: return .fail("unknown action \(action)")
            }
            guard !add.isEmpty || !remove.isEmpty else {
                return .fail("say what to change: action, add_labels or remove_labels")
            }
            return .from(labelIds(add).flatMap { added in self.labelIds(remove).flatMap { removed in self.api.modify(id: id, add: added, remove: removed) } }) { $0 }
        default:
            return .fail("unknown Gmail action")
        }
    }
}
