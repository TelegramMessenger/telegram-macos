import LoomCore
import LoomTelegram
@testable import ShareModalFixture

func sharemodalExamples() -> [ScreenExample] {
    let user = Peer(id: 1, displayTitle: "My account", isVerified: true)
    let normal = Peer(id: 2, displayTitle: "Ada Example")
    let scam = Peer(id: 3, displayTitle: "Scam", isScam: true, isFake: true, verificationIconFileId: 7)
    let fake = Peer(id: 4, displayTitle: "Fake", isFake: true, verificationIconFileId: 8)
    let verified = Peer(id: 5, displayTitle: "Verified", isVerified: true)
    let emoji = Peer(id: 6, displayTitle: "Emoji verified", isVerified: true, emojiStatus: 9)
    let thirdParty = Peer(id: 7, displayTitle: "Third party", emojiStatus: 9, verificationIconFileId: 10)
    let premium = Peer(id: 8, displayTitle: "Premium", isPremium: true)
    func example(_ name: String, top: [Peer] = [], recent: [Peer] = [], secrets: Bool = false,
                 selected: [Peer] = [], wait: Int32 = 0, comment: String = "", pending: Bool = false) -> ScreenExample {
        let single = !top.isEmpty || !recent.isEmpty
        return ScreenExample(name: name, state: ["multipleSelection": .bool(!single)],
                             events: ["primary": [], "rowMenu": ["peer:1"]]) { _ in
            let fixture = ShareFixture()
            let library = LoomLibraries(LoomTelegramLibraries.declarations)
            library.implementSource("share.items") { _, _, update in
                var rows = fixture.focused(user: user, top: top, recent: recent.map { Recent(peer: RenderedPeer(peer: $0)) })
                if secrets {
                    rows += [fixture.secretRow(peer: normal, secretPeerId: 20, drawSeparator: true),
                             fixture.secretRow(peer: user, secretPeerId: 21, drawSeparator: true)]
                }
                update(.record(["ready": true, "scope": "", "rows": .list(rows), "communityChildren": .record([:])]))
                return {}
            }
            library.implementSource("share.folders") { _, _, update in
                let folders = fixture.folders([.allChats, .filter(1, FolderTitle(text: "My folder"), nil, 0),
                                              .filter(2, FolderTitle(text: ""), nil, 0)])
                update(.record(["ready": true, "folders": .list(folders), "defaultId": 0]))
                return {}
            }
            library.implementSource("share.defaults") { _, _, update in
                update(.record(["ready": true, "selected": .list(fixture.defaults(selected))]))
                return {}
            }
            library.implementAction("share.submit") { args, call in
                call.send(args[0].text, [fixture.blocked(wait: wait, commentText: comment, pending: pending)])
            }
            return library
        }
    }
    return [
        example("picker and secret chats", secrets: true),
        example("popular and recent", top: [scam, fake, verified], recent: [emoji, thirdParty, premium]),
        example("recent only", recent: [normal]),
        example("selected self and peer", selected: [user, normal]),
        example("slow mode wait", selected: [normal], wait: 65),
        example("slow mode long wait", selected: [normal], wait: 6100),
        example("slow mode comment", selected: [normal], wait: 10, comment: "Hello"),
        example("slow mode pending supersedes comment", selected: [normal], wait: 10, comment: "Hello", pending: true),
    ]
}
