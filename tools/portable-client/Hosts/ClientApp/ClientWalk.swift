import CLoomHost
import Foundation
import Postbox
import TelegramCore

final class ClientWalk {
    private static let step = 0.1
    private static let climbs = 4

    private let main: ClientMain
    private let count: Int
    private let started = ClientPictures.now
    private var timer: ClientTimer?
    private var index = -1
    private var climbed = 0
    private var last = ClientPictures.now
    private var stall = 0.0
    private var since = ClientPictures.now
    private var settled = 0

    init(_ main: ClientMain, count: Int) {
        (self.main, self.count) = (main, count)
        timer = ClientTimer(Self.step, repeats: true) { [weak self] in self?.tick() }
    }

    private func tick() {
        let now = ClientPictures.now
        stall = max(stall, now - last - Self.step)
        last = now
        if index < 0 { return gather(now) }
        guard let history = main.history, now - since > 0.4, !history.isLoading || now - since > 8 else { return }
        if climbed == 0 { note("opened") }
        guard climbed < Self.climbs, !history.isLoading, history.climb() else { return next(now) }
        climbed += 1
        since = now
    }

    private func gather(_ now: Double) {
        guard let chats = main.chats else { return }
        let found = chats.ids.count
        if found != settled { (settled, since) = (found, now) }
        if found < count, chats.more() { return }
        guard found >= count || (found > 0 && now - since > 3) || now - started > 60 else { return }
        Log.warn("walk list \(found) chats, \(Int((now - started) * 1000)) ms, stall \(Int(stall * 1000)) ms")
        next(now)
    }

    private func note(_ event: String) {
        Log.warn("walk \(index + 1) \(event) \(main.history?.count ?? 0) rows, \(Int((ClientPictures.now - since) * 1000)) ms, stall \(Int(stall * 1000)) ms")
    }

    private func next(_ now: Double) {
        if index >= 0 { note("left") }
        index += 1
        (climbed, stall, since) = (0, 0, now)
        guard let ids = main.chats?.ids, index < min(count, ids.count) else {
            Log.warn("walk finished \(index) chats")
            exit(0)
        }
        main.open(PeerAndThreadId(peerId: ids[index], threadId: nil))
        loom_host_redraw()
    }
}
