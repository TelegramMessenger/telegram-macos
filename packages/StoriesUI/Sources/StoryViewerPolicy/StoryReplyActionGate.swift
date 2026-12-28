package struct StoryReplyScope<Peer: Equatable, Story: Equatable, Call: Equatable>: Equatable {
    let peer: Peer?, story: Story?, closed: Bool, live: Bool, call: Call?

    package init(peer: Peer?, story: Story?, closed: Bool, live: Bool, call: Call?) {
        (self.peer, self.story, self.closed, self.live, self.call) = (peer, story, closed, live, call)
    }
}

package final class StoryReplyActionGate {
    private var revision = 0, closed: Bool

    package init(closed: Bool) { self.closed = closed }

    package func update<Peer, Story, Call>(from old: StoryReplyScope<Peer, Story, Call>, to new: StoryReplyScope<Peer, Story, Call>) {
        if old != new { revision += 1 }
        closed = new.closed
    }

    package func captureValidity() -> () -> Bool {
        let currentRevision = revision
        return { [weak self] in self.map { !$0.closed && $0.revision == currentRevision } ?? false }
    }

    package func captureAction() -> () -> Bool {
        let isCurrent = captureValidity()
        var consumed = false
        return {
            defer { consumed = true }
            return !consumed && isCurrent()
        }
    }
}
