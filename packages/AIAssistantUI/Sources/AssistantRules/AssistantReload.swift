package struct AssistantReload {
    private var isRunning = false
    private var isOutdated = false

    package init() {}

    package mutating func start() -> Bool {
        isOutdated = isRunning
        isRunning = true
        return !isOutdated
    }

    package mutating func changed() {
        isOutdated = isRunning
    }

    package mutating func ended() -> Bool {
        defer { (isRunning, isOutdated) = (false, false) }
        return isOutdated
    }
}
