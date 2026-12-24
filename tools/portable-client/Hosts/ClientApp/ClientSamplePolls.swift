import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

extension ClientSample {
    private static let voterPage = 5
    private static let guests = ["Lena Falk", "Marco Rossi", "Yuki Tanaka", "Priya Nair", "Jonas Weber", "Sofia Costa", "Emil Larsen", "Hana Novak", "Omar Aziz", "Clara Dubois", "Felix Brandt", "Aiko Mori", "Pavel Dvorak", "Nina Rosen"].enumerated().map { index, name in
        let names = name.components(separatedBy: " "), id = Int64(100 + index)
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id), firstName: names[0], lastName: names[1], username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
                            flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func voters(_ postbox: Postbox, own: PeerId) -> (MessageId, TelegramMediaPoll) -> PollVoterPages.Source {
        { _, poll in
            let more = ValuePromise<Set<Data>>([])
            let people = postbox.transaction { transaction -> [Data: [PollResultsOptionState.Voter]] in
                transaction.updatePeersInternal(guests) { $1 }
                var free = guests[...], people: [Data: [PollResultsOptionState.Voter]] = [:]
                let now = Int32(Date().timeIntervalSince1970)
                for option in poll.results.voters ?? [] {
                    let count = Int(option.count ?? 0) - (option.selected ? 1 : 0), peers = (option.selected ? [transaction.getPeer(own)].compactMap { $0 } : []) + free.prefix(count).map { $0 as Peer }
                    people[option.opaqueIdentifier] = peers.enumerated().map { .init(peer: RenderedPeer(peer: $1), date: now - 5000 * Int32($0 + 1)) }
                    free = free.dropFirst(count)
                }
                return people
            }
            let pages = combineLatest(people, more.get()) |> map { people, more in
                Dictionary(uniqueKeysWithValues: people.map { option, voters in
                    let shown = more.contains(option) ? voters : Array(voters.prefix(voterPage))
                    return (option, PollVoterPages.Page(voters: shown, count: voters.count, isLoaded: true, canLoadMore: shown.count < voters.count))
                })
            }
            var opened: Set<Data> = []
            return (pages, { option in
                opened.insert(option)
                more.set(opened)
            })
        }
    }
}
