import Cocoa
import InlineStickerLayer
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomTelegram
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PollResultLoomLibrary {
    struct Screen {
        let state: [String: Value]
        let libraries: LoomLibraries
        let images: LoomPeerAvatars
        let onResult: (Value) -> Void
    }

    struct VoterPage: Equatable {
        let peers: [PollResultsOptionState.Voter]
        let loaded: Bool
        let loading: Bool
        let canLoadMore: Bool
        let count: Int?
    }

    static func make(context: any AccountContextProtocol, message: Message, scrollToOption: Data?) -> Screen? {
        guard let poll = message.media.lazy.compactMap({ $0 as? TelegramMediaPoll }).first else { return nil }
        let results = context.engine.messages.pollResults(messageId: message.id, poll: poll)
        let canCopy = context.account.postbox.peerView(id: message.id.peerId) |> map { view in
            let peer = peerViewMainPeer(view) ?? message.peers[message.id.peerId]
            return !message.flags.contains(.CopyProtected) && peer.map { !$0.isCopyProtected(cachedData: view.cachedData) } == true
        }
        return make(
            context: context,
            poll: poll,
            results: .single([:]) |> then(results.state |> map { state in
                state.options.mapValues { option in
                    VoterPage(peers: option.peers, loaded: option.hasLoadedOnce, loading: option.isLoadingMore, canLoadMore: option.canLoadMore, count: option.count)
                }
            }),
            canCopy: canCopy,
            scrollToOption: scrollToOption,
            loadMore: results.loadMore
        )
    }

    static func make(
        context: any AccountContextProtocol,
        poll: TelegramMediaPoll,
        results: Signal<[Data: VoterPage], NoError>,
        canCopy: Signal<Bool, NoError>,
        scrollToOption: Data? = nil,
        loadMore: @escaping (Data) -> Void
    ) -> Screen {
        let images = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let libraries = LoomLibraries([LoomTelegramLibraries.pollResults])
        let question = attributed(poll.text, entities: poll.textEntities, size: 18)
        let questionDisplay = NSMutableAttributedString(attributedString: question)
        questionDisplay.detectBoldColorInString(with: .bold(18))
        let questionSpans = spans(questionDisplay)
        let total = poll.results.totalVoters
        let counts = poll.options.map { option in
            poll.results.voters?.first { $0.opaqueIdentifier == option.opaqueIdentifier }?.count
        }
        let optionText = poll.options.map { attributed($0.text, entities: $0.entities, size: 11.5) }
        let options = poll.options.map(\.opaqueIdentifier)
        let optionIds = options.map { $0.base64EncodedString() }
        let ballot: [Value] = options.indices.map { index in
            let votes = counts[index]
            let voteRatio = total.flatMap { total in
                total > 0 ? votes.map { Double((Float($0) * 100) / Float(total)) } : nil
            }
            return [
                "id": .string(optionIds[index]),
                "text": spans(optionText[index]),
                "votes": votes.map { .int(Int($0)) } ?? .null,
                "voteRatio": voteRatio.map(Value.double) ?? .null
            ]
        }
        var copyAllowed = false
        var currentResults: [Data: VoterPage] = [:]

        libraries.implementSource("pollResults.state") { _, _, update in
            let disposable = (combineLatest(results, canCopy) |> deliverOnMainQueue).start(next: { results, canCopy in
                copyAllowed = canCopy
                currentResults = results
                let pages = options.indices.reduce(into: [String: Value]()) { pages, index in
                    guard (counts[index] ?? 0) > 0, let option = results[options[index]] else { return }
                    let voters = option.peers.compactMap { voter -> (Peer, Int32)? in
                        voter.peer.peer.map { ($0, voter.date) }
                    }
                    images.update(voters.map { $0.0 })
                    pages[optionIds[index]] = [
                        "count": option.count.map(Value.int) ?? .null,
                        "loaded": .bool(option.loaded),
                        "loading": .bool(option.loading),
                        "canLoadMore": .bool(option.canLoadMore),
                        "voters": .list(voters.map { voter($0.0, date: $0.1) })
                    ]
                }
                update(.record([
                    "question": questionSpans,
                    "canCopy": .bool(canCopy),
                    "pages": .record(pages)
                ]))
            })
            return {
                disposable.dispose()
                currentResults = [:]
                copyAllowed = false
            }
        }
        libraries.implementAction("pollResults.loadMore") { args, _ in
            guard let id = args.first?.asString.flatMap({ Data(base64Encoded: $0) }),
                  let option = currentResults[id], option.canLoadMore, !option.loading else { return }
            loadMore(id)
        }
        libraries.implementAction("pollResults.copy") { args, _ in
            guard copyAllowed, let id = args.first?.asString else { return }
            let text: NSAttributedString
            if id == "question" {
                text = question
            } else if let identifier = Data(base64Encoded: id), let index = options.firstIndex(of: identifier) {
                text = optionText[index]
            } else {
                return
            }
            if !LinkHooks.shared.globalLinkExecutor().copyAttributedString(text) {
                copyToClipboard(text.string)
            }
        }
        return Screen(
            state: [
                "quiz": .bool(poll.isQuiz),
                "total": total.map { .int(Int($0)) } ?? .null,
                "ballot": .list(ballot),
                "focus": scrollToOption.map { .string($0.base64EncodedString()) } ?? .null
            ],
            libraries: libraries,
            images: images,
            onResult: { value in
                guard let id = value.asString.flatMap(Int64.init) else { return }
                AppActions.perform(.pollResultsOpenPeerInfo, context, PeerId(id))
            }
        )
    }

    private static func attributed(_ text: String, entities: [MessageTextEntity], size: CGFloat) -> NSAttributedString {
        let attributed = NSMutableAttributedString()
        attributed.append(string: text, color: theme.colors.listGrayText, font: .normal(size))
        InlineStickerItem.apply(to: attributed, associatedMedia: [:], entities: entities, isPremium: true)
        return attributed
    }

    private static func spans(_ attributed: NSAttributedString) -> Value {
        var spans: [Value] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            let emoji = (attributes[TextInputAttributes.embedded] as? InlineStickerItem)?.customEmojiAttribute
            var span: [String: Value] = ["text": .string(emoji?.emoji ?? attributed.attributedSubstring(from: range).string)]
            if let emoji { span["emoji"] = .string(String(emoji.fileId)) }
            if let font = attributes[.font] as? NSFont, NSFontManager.shared.traits(of: font).contains(.boldFontMask) {
                span["weight"] = .string("semibold")
            }
            spans.append(.record(span))
        }
        return .list(spans)
    }

    private static func voter(_ peer: Peer, date: Int32) -> Value {
        let id = String(peer.id.toInt64())
        var badge = ""
        var mark = ""
        var markWidth = 16
        if let size = peerStatusControlSize(peer, left: false) {
            markWidth = Int(size.width)
            if peer.isScam {
                badge = "icon.peerScam"
            } else if peer.isFake {
                badge = "icon.peerFake"
            } else if peer.emojiStatus == nil {
                badge = peer.isVerified ? "icon.peerVerified" : "icon.peerPremium"
            } else {
                mark = "peerStatus:\(id)"
            }
        }
        let hasLeftMark = hasPeerStatusControl(peer, left: true)
        let trustKey = peer.isScam ? "VoiceOver.Common.Scam" :
            peer.isFake ? "VoiceOver.Common.Fake" :
            (peer.isVerified || hasLeftMark) ? "VoiceOver.Common.Verified" : ""
        return .record([
            "id": .string(id),
            "name": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "date": .string(stringForMediumDate(timestamp: date)),
            "badge": .string(badge),
            "mark": .string(mark),
            "markWidth": .int(markWidth),
            "leftMark": .string(hasLeftMark ? "peerStatus:\(id):left" : ""),
            "trustKey": .string(trustKey)
        ])
    }

    private static func hasPeerStatusControl(_ peer: Peer, left: Bool) -> Bool {
        (peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil) && !left || (left && peer.verificationIconFileId != nil)
    }

    private static func peerStatusControlSize(_ peer: Peer, left: Bool) -> NSSize? {
        guard hasPeerStatusControl(peer, left: left) else { return nil }
        var addition: NSSize = .zero
        if peer.isScam || peer.isFake {
            addition.width += 20
        }
        if peer.isVerified && peer.emojiStatus != nil, !left {
            addition.width += 18
        }
        return NSMakeSize(16 + addition.width, 16 + addition.height)
    }
}
