import Foundation

private func pollAgentObject(in text: String) -> [String: Any]? {
    var start: String.Index?
    var depth = 0
    var inString = false
    var escaped = false

    for index in text.indices {
        let character = text[index]
        if inString {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString = false
            }
        } else if character == "\"" {
            inString = start != nil
        } else if character == "{" {
            if start == nil { start = index }
            depth += 1
        } else if character == "}" {
            guard start != nil else { continue }
            depth -= 1
            if depth == 0, let start, let data = String(text[start ... index]).data(using: .utf8) {
                return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
        }
    }
    return nil
}

struct PollAgentPayload: Equatable {
    let kind: String
    let question: String
    let options: [String]
    let questionLimit: Int
    let optionLimit: Int

    var encoded: String? {
        let object: [String: Any] = ["kind": kind, "question": question, "options": options, "question_max": questionLimit, "option_max": optionLimit]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func decode(_ text: String) -> PollAgentPayload? {
        guard let object = pollAgentObject(in: text), let rawQuestion = object["question"] as? String, let rawOptions = object["options"] as? [Any] else {
            return nil
        }
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = rawOptions.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !question.isEmpty, question.utf16.count <= questionLimit, options.count == rawOptions.count, options.count == self.options.count else {
            return nil
        }
        guard options.allSatisfy({ !$0.isEmpty && $0.utf16.count <= optionLimit && !$0.contains("\n") }) else {
            return nil
        }
        if Set(options).count != options.count && Set(self.options).count == self.options.count {
            return nil
        }
        return PollAgentPayload(kind: kind, question: question, options: options, questionLimit: questionLimit, optionLimit: optionLimit)
    }
}
