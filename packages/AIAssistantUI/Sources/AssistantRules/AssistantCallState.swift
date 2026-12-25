package struct AssistantCallState {
    package var micEnabled = false
    package var speakers: [String] = []
    private var hasFailed = false

    package init() {}

    package var speaker: String? {
        speakers.isEmpty ? nil : speakers.sorted().joined(separator: " & ")
    }

    package mutating func failsForTheFirstTime() -> Bool {
        defer { hasFailed = true }
        return !hasFailed
    }
}
