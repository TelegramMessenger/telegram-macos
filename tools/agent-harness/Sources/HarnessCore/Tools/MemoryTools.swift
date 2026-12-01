import Foundation

extension ToolCatalog {
    static let memoryKind: [String: Any] = ["type": "string", "enum": MemoryItem.Kind.allCases.map(\.rawValue), "description": "profile (who they are), preference, person (someone in their life), project, routine (habits and patterns), fact."]

    public static let memory = ToolService(id: "memory", instructions: "Long-term memory about the user, kept on their Mac and shared by every chat, custom agent, background task and automation. Save small durable details the moment you learn them (names, family and colleagues, preferences, routines, projects, how they like answers) and recall before answering when the past may matter; recall also returns what deep memory learned on its own from conversations and app usage (\"learned\": events with dates, people, routines, patterns). One fact per memory. Never store passwords, codes, keys, card or account numbers.", unavailable: "memory is not available in this mode", timeout: 220, tools: [
        tool("remember", "Save one durable detail about the user so every chat and agent knows it from now on. A similar memory is updated instead of duplicated.", ["text": ["type": "string", "description": "One short fact in the third person, e.g. \"Prefers answers in Russian\" or \"Anna is their sister, lives in Berlin\"."], "kind": memoryKind], required: ["text"]),
        tool("recall", "Search the memory for what you know about a person, project or topic, by meaning as well as words, and past conversations with the user in any chat about it (\"what did we decide about the trip?\").", ["query": ["type": "string", "description": "A question or words to look for, in any language; empty returns the most recent memories."], "limit": ["type": "integer", "minimum": 1, "maximum": 50]]),
        tool("update_memory", "Correct a memory that changed.", ["id": ["type": "integer"], "text": ["type": "string"], "kind": memoryKind], required: ["id"]),
        tool("forget", "Delete a memory that is wrong or that the user asked you to forget.", ["id": ["type": "integer"]], required: ["id"]),
        tool("list_memory", "Everything in the memory, optionally of one kind, for when the user asks what you know about them.", ["kind": memoryKind]),
        tool("review_memory", "Review recent conversations now and update the memory, instead of waiting for the daily review.", [:]),
        tool("reflect_memory", "Think over everything remembered about the user, including past conversations and their routines in Telegram, to answer a question that needs reasoning across it (\"what do I usually do on Mondays?\", \"how has my plan for the trip changed?\", \"who do I talk to most about work?\"). Slower than recall; use recall for simple lookups.", ["question": ["type": "string"]], required: ["question"])
    ])
}

final class MemoryToolHandler: ToolHandler {
    private let memory: UserMemory
    private let source: String
    private let deep: DeepMemory?
    private let review: () -> Result<Int, HarnessFailure>

    init(memory: UserMemory, source: String = "chat", deep: DeepMemory? = nil, review: @escaping () -> Result<Int, HarnessFailure>) {
        self.memory = memory
        self.source = source
        self.deep = deep
        self.review = review
    }

    private func synced(_ reply: ToolReply) -> ToolReply {
        deep?.scheduleSync(memory: memory, usage: nil)
        return reply
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        let kind = arguments.optionalString("kind").flatMap(MemoryItem.Kind.init(rawValue:))
        switch tool {
        case "remember":
            return synced(.from(memory.remember(arguments.string("text"), kind: kind ?? .fact, source: arguments.optionalString(InjectionGuard.sourceParameter) ?? source)) { item in
                ["memory": item.json, "message": "Saved. Every chat and agent knows this now."]
            })
        case "recall":
            let limit = min(max(arguments.int("limit") ?? 10, 1), 50)
            let query = arguments.string("query")
            let scored = memory.searchScored(query, limit: limit)
            let hits = scored.map(\.item)
            let formatter = ISO8601DateFormatter()
            let conversations = memory.searchConversations(query, limit: 3).map { ["chat": $0.chat, "date": formatter.string(from: $0.date), "user": String($0.user.prefix(800)), "you": String($0.reply.prefix(800))] }
            let meaning = memory.index?.isEnabled == true
            var result: [String: Any] = ["memories": scored.map { hit in hit.relevance.map { hit.item.json.merging(["relevance": NSDecimalNumber(string: String(format: "%.2f", $0))]) { $1 } } ?? hit.item.json }, "count": hits.count, "conversations": conversations, "search": meaning ? "meaning and words" : "words only"]
            if !meaning {
                result["search_note"] = "Saved memories are matched by their words here: meaning search over them needs an embeddings model, which the current model provider doesn't offer. Deep memory (learned) searches by meaning when it answers."
            }
            if let deep, deep.isActive, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let until = deep.recallPausedUntilDate {
                    result["learned_error"] = "deep memory is paused after several slow answers; it is tried again from \(ISO8601DateFormatter().string(from: until))"
                } else {
                    switch deep.toolRecall(query, maxTokens: min(limit, 20) * 120) {
                    case let .success(found):
                        result["learned"] = found.prefix(limit).map(\.json)
                    case let .failure(error):
                        result["learned_error"] = error.message
                        if let pending = deep.pendingOperations() {
                            result["learned_status"] = pending > 0 ? "deep memory is still learning \(pending)\(pending >= 100 ? "+" : "") queued item\(pending == 1 ? "" : "s") from chats, which slows recall until it catches up" : "deep memory is running with nothing queued, so it is just slow right now; Share Diagnostics in Dictator shows its log"
                        } else {
                            result["learned_status"] = "deep memory didn't report its queue either; it may be restarting or overloaded"
                        }
                    }
                }
            }
            return .ok(result)
        case "update_memory":
            guard let id = arguments.int("id") else {
                return .fail("id is required")
            }
            return synced(.from(memory.update(id: id, text: arguments.optionalString("text"), kind: kind)) { ["memory": $0.json] })
        case "forget":
            guard let id = arguments.int("id") else {
                return .fail("id is required")
            }
            return memory.forget(id: id) ? synced(.ok(["forgotten": id])) : .fail("no memory #\(id)")
        case "list_memory":
            let items = memory.all.filter { kind == nil || $0.kind == kind }
            return .ok(["memories": items.map(\.json), "count": items.count])
        case "review_memory":
            return .from(review()) { ["changes": $0] }
        case "reflect_memory":
            let question = arguments.string("question").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty else {
                return .fail("question is required")
            }
            guard let deep, deep.isActive else {
                return .fail("deep memory is off, so reflect_memory can't run; use recall instead")
            }
            return .from(deep.reflect(question)) { ["answer": $0, "note": "Built from what deep memory learned; it may be incomplete or out of date."] }
        default:
            return .fail("unknown memory action")
        }
    }
}
