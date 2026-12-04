def section(source, start, end):
    begin = source.index(start)
    return source[begin:source.index(end, begin)]


def fixture_sources(repo, source, files, destination):
    destination.mkdir(exist_ok=True)
    session = (source / "ShareModalLoomLibrary.swift").read_text()
    utils = repo / "packages/TelegramUtils/Sources/TelegramUtils"
    timer = section((utils / "TimeFormatting.swift").read_text(), "public func slowModeTooltipText(", "public enum TimeIntervalUnit")
    accessor = next(line for line in (utils / "Strings+TelegramUtils.swift").read_text().splitlines() if "func slowModeToolTip(" in line)
    methods = section(session, "    private func secretRow(", "    private static func parseActivation(")
    folders = section(session, "            var map: [Int32: ChatListFilter]", "            if map[0]")
    defaults = section(session, "            let list: [Value] = peers.map", '            update(.record(["ready"')
    entries = section(session, "            var seen = Set<PeerId>()\n            var entries:", "            self.avatars.update(allPeers)")
    focused = section(session[session.index(entries):], "            let build: (Set<PeerId>)", "            update(self.itemsPayload")
    restrictions = section(session, "                enum FailedTarget", "                let runInvoke:")
    restrictions = restrictions.replace("                let sendPaidMessageStars = values.2\n", "")
    outcome = section(session, "    private enum SubmitOutcome", "    private func sharePaidMessageStars(")
    blocked = section(session, "            case let .blocked(", "        }, error:")
    swift = f'''import Foundation
import Localization
import LoomCore

extension L {{
    enum FixtureChannel {{
{accessor}
    }}
}}
{timer.replace("L.channel.", "L.FixtureChannel.")}
extension ShareFixture {{
    func folders(_ tabs: [ChatListFilter]) -> [Value] {{
{folders}
        return records
    }}
    func defaults(_ peers: [Peer]) -> [Value] {{
        let selfPeerId = context.peerId
{defaults}
        return list
    }}
    func focused(user: Peer, top: [Peer], recent: [Recent]) -> [Value] {{
{entries}
{focused}
        return build([])
    }}
    func blocked(wait: Int32, commentText: String, pending: Bool) -> Value {{
        func run() -> Single<SubmitOutcome> {{
            let peer = Peer(id: 10, displayTitle: "Group")
            let peerAndData = [(peer, Optional(CachedData(slowModeValidUntilTimestamp: wait)))]
            let unsentIds = pending ? [peer.id] : []
{restrictions}
            return .single(.done)
        }}
        var result = Value.null
        func reply(_ value: Value) {{ result = value }}
        switch run().value {{
        case .cancelled, .done, .incomplete: break
{blocked}
        return result
    }}
{outcome}
{methods.replace("private func secretRow", "func secretRow").replace("private func peerRow", "func peerRow")}
}}
'''
    result = destination / "ShareModalPresenter.swift"
    result.write_text(swift)
    return [result, source / "Strings+ShareUI.swift"]
