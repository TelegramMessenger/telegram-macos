import LoomCore
import LoomTelegram
@testable import GroupCallSettingsFixture

func groupCallSettingsExamples() -> [ScreenExample] {
    let account = Peer()
    let chat = Peer(id: .init(value: 30), isGroup: true, groupAccess: .init(isCreator: true))
    let channel = FoundPeer(peer: .init(id: .init(value: 9007199254740993), displayTitle: FixtureDomain.strings[2], isChannel: true), subscribers: 21)
    let group = FoundPeer(peer: .init(id: .init(value: 20), displayTitle: FixtureDomain.strings[3], isSupergroup: true), subscribers: 2)
    let unknown = FoundPeer(peer: .init(id: .init(value: 40), displayTitle: ""), subscribers: 0)
    let noCount = FoundPeer(peer: .init(id: .init(value: 50), displayTitle: "Channel", isChannel: true))
    let now: Int32 = 1_700_000_000
    let devices: Value = [
        "ready": true,
        "input": [["id": "mic", "title": "Built-in Microphone", "available": true]],
        "output": [
            ["id": "speakers", "title": "Built-in Speakers", "available": true],
            ["id": "headphones", "title": "Headphones", "available": false],
        ],
        "selected": ["input": "", "output": "missing"],
    ]

    func example(_ name: String, state: GroupCallUIState? = .init(), peer: Peer? = chat,
                 list: [FoundPeer]? = [], joinAs: PeerId = account.id, settings: VoiceCallSettings = .init(),
                 permission: Bool? = nil, credentials: GroupCallStreamCredentials? = nil, timeOffset: Int32 = 0,
                 captionsAvailable: Bool = false, captionsOn: Bool = false, hidden: Bool = true,
                 recordName: String = "", recordVideo: Bool = true, portrait: Bool = false) -> ScreenExample {
        ScreenExample(
            name: name,
            state: ["hideKey": .bool(hidden), "recordName": .string(recordName), "recordVideo": .bool(recordVideo), "portrait": .bool(portrait)],
            functions: ["calls.devices": devices, "calls.inputLevel": 18, "time.now": .double(Double(now) + 0.9)],
            events: [
                "presented": [], "key": ["return"], "menu": ["input"], "inputPicked": ["mic"],
                "outputPicked": [""], "startRecording": [], "stopRecording": [], "copyCredential": ["stream-key"],
                "revokeKey": [], "shortcutRecorded": [], "willDisappear": [],
            ],
            accessibilityTapRoles: ["radioButton"],
            presentationFunctions: ["calls.countdown", "groupcall.credential"],
            observedSlots: ["hideKey", "recordName", "recordVideo", "portrait", "editingShortcut", "title"]
        ) { _ in
            let libraries = LoomTelegramLibraries.registry()
            GroupCallDisplayAsLoomLibrary.implementCountdown(libraries)
            libraries.implementSource("groupcall.state") { _, _, update in
                if let state {
                    update(GroupCallSettingsLoomLibrary.record(state: state, settings: settings, peer: peer, accountPeer: account,
                                                              joinAs: joinAs, list: list, permission: permission, credentials: credentials,
                                                              revision: 2, timeOffset: timeOffset))
                }
                return {}
            }
            libraries.implementSource("groupcall.captions") { _, _, update in
                update(captionsRecord(captionsAvailable, .init(isEnabled: captionsOn)))
                return {}
            }
            libraries.implement("groupcall.credential") { args in
                .string((args.first?.asString == "server-url" ? credentials?.url : credentials?.streamKey) ?? "")
            }
            return libraries
        }
    }

    var examples = [
        example("waiting-for-call", state: nil),
        example("waiting-for-peers", list: nil),
        example("empty-peers"),
        example("one-peer", list: [channel], joinAs: channel.peer.id),
        example("many-peers-in-source-order", list: [channel, group, unknown, noCount], joinAs: group.peer.id),
        example("no-peer", peer: nil, list: nil),
        example("missing-call-peer", state: .init(peer: nil, videoCount: 2)),
        example("scheduled", state: .init(state: .init(scheduleTimestamp: now + 3600))),
        example("non-manager", state: .init(state: .init(title: "", canManageCall: false, defaultParticipantMuteState: nil, messagesEnabled: nil)), list: [group]),
        example("video", state: .init(state: .init(title: FixtureDomain.strings[2], defaultParticipantMuteState: .muted), videoCount: 2), recordName: "Interview", portrait: true),
        example("gigagroup-with-video", state: .init(peer: .init(isGigagroup: true), videoCount: 1)),
        example("broadcast-without-video", state: .init(peer: .init(isChannel: true))),
        example("stream-awaiting-credentials", state: .init(state: .init(isStream: true)), list: [channel]),
        example("stream-credentials", state: .init(state: .init(isStream: true)), credentials: .init()),
        example("stream-revealed-empty-credentials", state: .init(state: .init(isStream: true)), credentials: .init(url: "", streamKey: ""), hidden: false),
        example("permission-unknown", settings: .init(mode: .always), captionsAvailable: true, recordVideo: false),
        example("permission-denied", settings: .init(mode: .pushToTalk, pushToTalk: .init(string: "Option F")), permission: false, captionsAvailable: true, captionsOn: true),
        example("permission-granted", settings: .init(mode: .pushToTalk), permission: true),
        example("unavailable-captions-enabled", captionsOn: true),
        example("messages-on-read-only", state: .init(state: .init(messagesEnabled: .init(isEnabled: true, canChange: false)))),
        example("messages-on-editable", state: .init(state: .init(messagesEnabled: .init(isEnabled: true, canChange: true)))),
        example("negative-clock-offset", state: .init(state: .init(recordingStartTimestamp: now - 60 - 9)), timeOffset: -9),
        example("future-start", state: .init(state: .init(recordingStartTimestamp: now + 5))),
    ]
    for duration in [59, 60, 3599, 3600, 86399, 86400, 2 * 86400, 5 * 86400, 7 * 86400, 30 * 86400, 360 * 86400, 730 * 86400] {
        let offset: Int32 = 42
        examples.append(example("recording-\(duration)-seconds", state: .init(state: .init(recordingStartTimestamp: now - Int32(duration) + offset)), timeOffset: offset))
    }
    return examples
}
