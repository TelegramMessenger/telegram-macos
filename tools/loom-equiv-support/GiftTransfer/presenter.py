def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()

    def between(start, end):
        return source.split(start, 1)[1].split(end, 1)[0]

    initial_search = between('implementSource("giftTransfer.search") { args, _, update in\n', "\n\n            let local = ")
    recipients = between("frequent, visibility in\n", "\n            })")
    search = between("local, remote, visibility in\n", "\n            })")
    eligibility = source[source.index("    private static func canReceive"):source.index("    private static func frequentContacts")]
    rows = source[source.index("    private static func row("):]
    fixture = """import Foundation
import LoomCore
import LoomTelegram

enum GiftTransferLoomLibrary {
    static func fixture(_ input: GiftTransferInput) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.giftTransfer])
        let context = input.context
        let visibility = input
        let avatars = LoomPeerAvatars()
        var listedPeers: Set<PeerId> = []
        var searchPeers: Set<PeerId> = []
        libraries.implementSource("giftTransfer.recipients") { _, _, update in
            let contacts = input.contacts
            let frequent = input.frequent
            let birthdays = input.birthdays
""" + recipients + """
            return {}
        }
        libraries.implementSource("giftTransfer.search") { args, _, update in
""" + initial_search + """
            guard input.localReady else { return {} }
            let local = input.local
            let remote = input.remote
""" + search + """
            return {}
        }
        return libraries
    }
""" + eligibility + rows
    destination.mkdir(exist_ok=True)
    result = destination / path.name
    result.write_text(fixture)
    return [result]
