import LoomCore
import LoomTelegram
@testable import NotificationCategoryFixture

func notificationcategoryExamples() -> [ScreenExample] {
    let names = FixtureDomain.strings
    let clock = FixtureDate.now
    func peer(_ id: Int, _ title: String) -> EnginePeer {
        EnginePeer(id: PeerId(value: Int64(id)), displayTitle: title)
    }
    let times: [Int32] = [clock - 1, clock, clock + 1, .max - 2, .max - 1, .max]
    var exceptions = times.enumerated().map { index, time in
        NotificationException(peer: peer(index + 1, names[index % names.count]), settings: .init(
            muteState: .muted(until: time), messageSound: .none, displayPreviews: index % 2 == 0 ? .show : .hide))
    }
    exceptions.append(NotificationException(peer: peer(7, "Seven"), settings: .init(muteState: .unmuted)))
    exceptions.append(NotificationException(peer: peer(8, "Eight"), settings: .defaultSettings))
    let sounds = NotificationSoundList(sounds: [.init(9, nil, voice: true), .init(10, "file.name.m4a")])
    func example(_ name: String, _ category: NotificationSettingsCategory, _ global: MessageNotificationSettings,
                 _ peers: [NotificationException] = [], loaded: Bool = true, recent: [EnginePeer] = [],
                 tone: PeerMessageSound = .default, menu: String = "1") -> ScreenExample {
        ScreenExample(name: name, state: ["stories": .bool(category == .stories), "focus": "sound", "menuId": .string(menu)],
                      events: ["appear": [], "menu": [.string(menu)], "exceptionMenu": [category == .stories ? "sender" : "previews"],
                               "deleteAll": [], "muteUntil": [.int(Int(clock))]]) { _ in
            let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
            libraries.implementSource("notifications.category") { _, _, update in
                let settings = GlobalNotificationSettingsSet(privateChats: global, groupChats: global, channels: global)
                update(NotificationCategoryLoomLibrary.record(category: category, settings: settings, inAppTone: tone,
                                                              soundList: sounds, exceptions: peers, loaded: loaded, automatic: recent))
                return {}
            }
            return libraries
        }
    }
    let storyPeer = NotificationException(peer: peer(1, names[3]), settings: .init(
        storySettings: .init(mute: .unmuted, hideSender: .hide)))
    let recent = [storyPeer.peer, peer(9, names[2])]
    return [
        ScreenExample(name: "initial", functions: ["notifications.category": .record(["ready": false])]),
        example("loading", .privateChats, .init(), loaded: false),
        example("disabled-empty", .channels, .init(enabled: false)),
        example("mute-boundaries", .privateChats, .init(enabled: false, displayPreviews: false, sound: .cloud(fileId: 10)), exceptions),
        example("one", .groupChats, .init(sound: .bundledModern(id: -1)), [exceptions[0]]),
        example("classic", .channels, .init(sound: .bundledClassic(id: 7))),
        example("missing-cloud", .privateChats, .init(sound: .cloud(fileId: .max))),
        example("voice", .privateChats, .init(sound: .cloud(fileId: 9))),
        example("default-cloud", .privateChats, .init(sound: defaultCloudPeerNotificationSound), tone: .cloud(fileId: .max)),
        example("stories-auto", .stories, .init(storySettings: .init(hideSender: .hide)), [storyPeer], recent: recent, menu: "9"),
        example("stories-muted", .stories, .init(storySettings: .init(mute: .muted, sound: .none)), [storyPeer], recent: recent),
        example("stories-all", .stories, .init(storySettings: .init(mute: .unmuted, sound: .bundledClassic(id: 19))), recent: recent),
    ]
}
