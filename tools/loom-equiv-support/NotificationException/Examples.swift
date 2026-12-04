import LoomCore
import LoomTelegram
@testable import NotificationExceptionFixture

func notificationexceptionExamples() -> [ScreenExample] {
    let files: [NotificationSoundList.NotificationSound] = [
        .init(29, FixtureDomain.strings[3] + ".a.m4a"), .init(.max, FixtureDomain.strings[2] + ".m4a"),
        .init(1, nil, voice: true), .init(2, ""), .init(3, nil), .init(4, ".hidden"),
    ]
    func example(_ name: String, _ category: NotificationSettingsCategory, _ settings: TelegramPeerNotificationSettings,
                 global: MessageNotificationSettings = .init(), sounds: [NotificationSoundList.NotificationSound]? = [],
                 limit: Int = 1, isNew: Bool = false, automatic: Bool = false, appTone: PeerMessageSound = .default) -> ScreenExample {
        ScreenExample(name: name, state: ["peer": "9007199254740993", "stories": .bool(category == .stories),
                                          "isNew": .bool(isNew), "automatic": .bool(automatic), "menuId": "cloud.29"],
                      events: ["primary": [], "menu": ["cloud.29"], "toneMenu": ["remove"], "uploaded": ["cloud.17"]]) { _ in
            let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
            libraries.implementSource("notifications.exception") { _, _, update in
                let globals = GlobalNotificationSettingsSet(privateChats: global, groupChats: global, channels: global)
                update(NotificationExceptionLoomLibrary.record(category: category, settings: settings, global: globals,
                                                               inAppTone: appTone, sounds: sounds, maxSaved: limit))
                return {}
            }
            return libraries
        }
    }
    return [
        ScreenExample(name: "initial", functions: ["notifications.exception": .record(["ready": false])]),
        example("unloaded", .groupChats, .init(messageSound: .cloud(fileId: 9)), sounds: nil, limit: 0),
        example("missing", .channels, .init(messageSound: .cloud(fileId: 9)), global: .init(sound: .none), limit: -1),
        example("saved", .privateChats, .init(muteState: .unmuted, messageSound: .cloud(fileId: .max), displayPreviews: .hide),
                global: .init(sound: .cloud(fileId: 29)), sounds: files, limit: files.count, isNew: true),
        example("expires-now", .privateChats, .init(muteState: .muted(until: FixtureDate.now), displayPreviews: .show),
                global: .init(displayPreviews: false, sound: .bundledClassic(id: -1)), sounds: [files[0]]),
        example("future", .privateChats, .init(muteState: .muted(until: FixtureDate.now + 1)),
                global: .init(sound: defaultCloudPeerNotificationSound), appTone: .bundledModern(id: 31)),
        example("native-default-settings", .privateChats, .defaultSettings, isNew: true),
        example("new-inherits-off", .privateChats, .init(), global: .init(enabled: false), isNew: true),
        example("stories-auto", .stories, .init(), global: .init(storySettings: .init(hideSender: .hide)), automatic: true),
        example("stories-new", .stories, .init(), global: .init(storySettings: .init(mute: .unmuted)), isNew: true),
        example("stories-override", .stories, .init(storySettings: .init(mute: .unmuted, hideSender: .show, sound: .bundledClassic(id: 7))),
                global: .init(storySettings: .init(mute: .muted, sound: .bundledModern(id: 3)))),
        example("stories-muted", .stories, .init(storySettings: .init(mute: .muted, hideSender: .hide))),
    ]
}
