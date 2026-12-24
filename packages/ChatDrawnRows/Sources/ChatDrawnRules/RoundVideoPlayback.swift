public struct RoundVideoPlayback<Media: Equatable> {
    public let data: Media?
    private let clock: AnyObject?

    public init(data: Media?, clock: AnyObject?, playable: Bool, autoplay: @autoclosure () -> Bool) {
        self.clock = clock
        self.data = playable && (clock != nil || autoplay()) ? data : nil
    }

    public func needsReset(after previous: Self?, forced: Bool) -> Bool {
        guard let data, let previous, previous.data == data else { return false }
        return previous.clock !== clock || (forced && clock != nil)
    }
}
