import Foundation

extension ToolCatalog {
    public static let phone = ToolService(id: "phone", instructions: "Real outbound phone calls through the user's phone-call provider in Dictator (the key stays on the Mac). An AI voice talks for the user with the goal you give and says it's an AI assistant. Use it only when the user asks for a call. Agree on the number, the goal and what to say first in the chat before calling; calls need the user's yes on the Mac unless they turned that off in Dictator. Emergency, short, service and premium numbers are refused. Calls cost money per minute.", unavailable: "Phone calls aren't set up. Ask the user to add a Bland AI key in Dictator → Plugins → Phone Calls.", timeout: (PhoneCalls.maximumMinutes + 3) * 60, tools: [
        tool("call", "Call a phone number. An AI voice says it's an AI assistant calling for the user (caller_name), pursues the goal and hangs up. With wait (default true) this returns when the call ends with status, minutes, who answered, the provider's summary and the transcript; with wait false it returns the call_id at once, then use status. The user must allow each call on the Mac.",
             ["to": ["type": "string", "description": "Number in international format with the country code, like +14155550123."], "goal": ["type": "string", "description": "What the call is for and what to find out or arrange, with the facts the voice may share."], "caller_name": ["type": "string", "description": "Whose behalf the AI calls on, as the other person should hear it (usually the user's first name)."], "first_sentence": ["type": "string", "description": "The first thing the voice says after the AI disclosure."], "language": ["type": "string", "description": "Language code, like en, ru, de (default en)."], "voice": ["type": "string", "description": "Provider voice name; leave empty for the default."], "max_minutes": ["type": "integer", "description": "Longest the call may last, 1-30 (default 5)."], "wait": ["type": "boolean", "description": "Wait for the call to end (default true)."]], required: ["to", "goal"]),
        tool("status", "Check a call placed with call: status, minutes so far, who answered, the summary and cost once it ends.",
             ["call_id": ["type": "string"]], required: ["call_id"]),
        tool("transcript", "Read a call's transcript so far or after it ended.",
             ["call_id": ["type": "string"]], required: ["call_id"]),
        tool("hang_up", "End a call that is still in progress.",
             ["call_id": ["type": "string"]], required: ["call_id"])
    ])
}

final class PhoneToolHandler: ToolHandler {
    static let transcriptLimit = 6000

    private let calls: PhoneCalls
    private let confirm: (MacConfirmation) -> Bool
    private let sleep: (TimeInterval) -> Void

    init(calls: PhoneCalls, sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }, confirm: @escaping (MacConfirmation) -> Bool) {
        self.calls = calls
        self.sleep = sleep
        self.confirm = confirm
    }

    static func trimmed(_ transcript: String) -> String {
        guard transcript.count > transcriptLimit else {
            return transcript
        }
        return "…" + String(transcript.suffix(transcriptLimit))
    }

    static func json(_ state: PhoneCallState, record: PhoneCallRecord?, transcript: Bool) -> [String: Any] {
        var json: [String: Any] = ["call_id": state.id, "status": state.status, "ended": state.isFinal]
        if let record {
            json["to"] = record.to
        }
        if let minutes = state.minutes {
            json["minutes"] = (minutes * 10).rounded() / 10
        }
        if let answeredBy = state.answeredBy {
            json["answered_by"] = answeredBy
        }
        if let summary = state.summary {
            json["summary"] = summary
        }
        if let price = state.price {
            json["cost_usd"] = (price * 100).rounded() / 100
        }
        if let error = state.error {
            json["error"] = error
        }
        if transcript || state.isFinal {
            json["transcript"] = trimmed(state.transcript)
        }
        return json
    }

    func call(_ tool: String, body: Data) -> ToolReply {
        let arguments = ToolArguments(body)
        guard calls.isConnected else {
            return .fail(ToolCatalog.phone.unavailable)
        }
        switch tool {
        case "call":
            let placed = calls.place(to: arguments.string("to"), goal: arguments.string("goal"), caller: arguments.optionalString("caller_name"), firstSentence: arguments.optionalString("first_sentence"), language: arguments.optionalString("language"), voice: arguments.optionalString("voice"), maxMinutes: arguments.int("max_minutes"), confirm: confirm)
            switch placed {
            case let .failure(error):
                return .fail(error.message)
            case let .success(record):
                guard arguments.bool("wait") ?? true else {
                    return .ok(["call_id": record.id, "status": record.status, "to": record.to, "note": "The call is being placed. Check it with status."])
                }
                let limit = TimeInterval((arguments.int("max_minutes").map { max(1, min(PhoneCalls.maximumMinutes, $0)) } ?? PhoneCalls.defaultMinutes) * 60 + 120)
                return .from(calls.wait(id: record.id, timeout: limit, sleep: sleep)) { PhoneToolHandler.json($0, record: record, transcript: true) }
            }
        case "status", "transcript":
            let id = arguments.trimmed("call_id")
            guard !id.isEmpty else {
                return .fail("call_id is required")
            }
            let record = calls.history.first { $0.id == id }
            return .from(calls.state(id: id)) { PhoneToolHandler.json($0, record: record, transcript: tool == "transcript") }
        case "hang_up":
            let id = arguments.trimmed("call_id")
            guard !id.isEmpty else {
                return .fail("call_id is required")
            }
            return .from(calls.hangUp(id: id)) { _ in ["call_id": id, "hung_up": true] }
        default:
            return .fail("unknown phone tool \(tool)")
        }
    }
}
