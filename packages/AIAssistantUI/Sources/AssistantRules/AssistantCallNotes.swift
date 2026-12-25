import Foundation

package enum AssistantCallNews: Equatable {
    case nothingHeard(minutes: Int)
    case notTranscribed(String, minutes: Int)
    case writing(minutes: Int)
    case cutOff
    case cutOffUnheard
}

package enum AssistantCallEnding: Equatable {
    case wait
    case say(AssistantCallNews)
    case ask(String, saying: AssistantCallNews)
}

package struct AssistantCallNotes {
    private static let votesNeeded = 3
    private static let lettersNeeded = 20

    package private(set) var journal: AssistantCallJournal
    package private(set) var language: String?
    private var votes: [String: Int] = [:]

    package init(_ journal: AssistantCallJournal) {
        self.journal = journal
    }

    package mutating func begin(at now: Date) {
        journal.started = now
    }

    @discardableResult
    package mutating func hear(_ text: String, in language: String?, from speaker: String?, at start: Double, isInvented: (String) -> Bool) -> Bool {
        let words = trimmed(text)
        guard !words.isEmpty, !isInvented(words) else { return false }
        if self.language == nil, let language, words.count >= AssistantCallNotes.lettersNeeded {
            votes[language, default: 0] += 1
            if votes[language] == AssistantCallNotes.votesNeeded { self.language = language }
        }
        journal.parts.append((start, speaker, words))
        return true
    }

    @discardableResult
    package mutating func agentRemoved(_ id: Int) -> Bool {
        guard journal.agent == id else { return false }
        journal.agent = nil
        return true
    }

    package func end(after seconds: Double, failure: String?, date: String, isLocked: Bool) -> AssistantCallEnding {
        guard !isLocked else { return .wait }
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard journal.parts.isEmpty else { return .ask(journal.prompt(date: date, minutes: minutes), saying: .writing(minutes: minutes)) }
        return .say(failure.map { .notTranscribed($0, minutes: minutes) } ?? .nothingHeard(minutes: minutes))
    }
}

extension AssistantCallJournal {
    package func cutOff(date: String) -> AssistantCallEnding {
        guard !parts.isEmpty else { return .say(.cutOffUnheard) }
        let note = " Telegram quit before the call ended, so the transcript stops early; say so in the notes."
        return .ask(prompt(date: date, minutes: minutes, note: note), saying: .cutOff)
    }

    func prompt(date: String, minutes: Int, note: String = "") -> String {
        """
        [Call transcript · \(heading) · \(date) · \(minutes) min]
        \(AssistantCallTranscript.text(parts))
        [End of transcript]

        This is a Whisper transcript of the user's Telegram call, recorded on their Mac. Lines are labelled with who was speaking: in group calls from Telegram's speaking indicator, in one-to-one calls from the user's microphone versus the call audio ("You" is the user). Labels can be wrong when people talk over each other. Write the notes in the language people spoke on the call; if parts of the transcript look like a mistranscription in the wrong language, say what the call was likely about instead of translating the garble.\(note) Write the call notes now, following your instructions, and show them as a widget without asking: summary, key points, decisions, action items as checkboxes, and the speaker-labelled transcript in a collapsible section (keep the start and the end if all of it doesn't fit). Keep the transcript for follow-up questions.
        """
    }
}
