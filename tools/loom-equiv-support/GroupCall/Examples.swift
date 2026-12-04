import LoomCore
import LoomTelegram
@testable import GroupCallFixture

func groupCallExamples() -> [ScreenExample] {
    func example(_ name: String, _ state: CallInput) -> ScreenExample {
        ScreenExample(name: name, functions: ["groupCallScreen.hasScreencastPicker": false]) { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("groupCallScreen.state") { _, _, update in
                update(callRecord(state))
                return {}
            }
            return libraries
        }
    }

    var examples = [
        example("loading", CallInput()),
        example("scheduled-with-summary", CallInput(isScheduled: true, summaryState: .init(participantCount: 21))),
        example("speaking-over-count", CallInput(summaryState: .init(participantCount: 2), speakingNames: "Ada, Ben")),
        example("stream-without-peer", CallInput(isStream: true, peer: nil)),
        example("creator-timeout", CallInput(isStream: true, peer: .init(groupAccess: .init(isCreator: true)), now: 11)),
        example("viewer-timeout", CallInput(isStream: true, peer: .init(displayTitle: "A & B %@"), now: 11)),
        example("empty-viewer-name", CallInput(isStream: true, peer: .init(displayTitle: ""), now: 11)),
        example("local-and-remote-video", CallInput(videoPeers: [.init(id: 1), .init(displayTitle: "Ada"), .init(id: 3, displayTitle: "")]))
    ]
    for count in FixtureDomain.pluralCounts {
        examples.append(example("members-\(count)", CallInput(summaryState: .init(participantCount: count))))
        examples.append(example("viewers-\(count)", CallInput(isStream: true, summaryState: .init(participantCount: count))))
    }
    return examples
}
