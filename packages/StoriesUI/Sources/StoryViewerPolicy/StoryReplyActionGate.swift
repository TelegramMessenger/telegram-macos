import Foundation

package struct StoryReplyScope<Peer: Equatable, Story: Equatable, Call: Equatable>: Equatable {
    let peer: Peer?
    let story: Story?
    let closed: Bool
    let live: Bool
    let call: Call?

    package init(peer: Peer?, story: Story?, closed: Bool, live: Bool, call: Call?) {
        self.peer = peer
        self.story = story
        self.closed = closed
        self.live = live
        self.call = call
    }
}

/// A deferred reply belongs to the viewer scope in which it started, even if the viewer returns to that scope later.
package final class StoryReplyActionGate {
    private var revision = UUID()
    private var closed: Bool

    package init(closed: Bool) { self.closed = closed }

    package func update<Peer, Story, Call>(from old: StoryReplyScope<Peer, Story, Call>, to new: StoryReplyScope<Peer, Story, Call>) {
        if old != new { revision = UUID() }
        closed = new.closed
    }

    package func captureValidity() -> () -> Bool {
        let currentRevision = revision
        return { [weak self] in
            guard let self, !self.closed else { return false }
            return self.revision == currentRevision
        }
    }

    package func captureAction() -> () -> Bool {
        let isCurrent = captureValidity()
        var consumed = false
        return {
            guard !consumed else { return false }
            consumed = true
            return isCurrent()
        }
    }
}
