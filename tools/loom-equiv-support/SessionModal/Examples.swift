import LoomCore
import LoomTelegram
import SessionModalFixture

func sessionModalExamples() -> [ScreenExample] {
    let events: [String: [Value]] = ["appear": [], "primary": [], "close": [], "toggle": ["unknown"], "location": [""]]
    let observed: Set<String> = ["primaryButton", "closed", "updating", "locating", "terminating"]
    let defaults: [String: Value] = [
        "device": "MacBook Pro", "renamedDevice": .null, "app": "Telegram", "version": "12.1",
        "platform": " macOS ", "system": " 26.1", "official": true, "ip": " 192.0.2.55",
        "country": " Canada ", "region": " Vancouver\n", "secret": false, "calls": true,
    ]
    func example(_ name: String, current: Bool = false, sticker: String? = "device_mac", rgb: UInt32? = 0x0079ff,
                 keyPaths: [String] = [], fields: [String: Value] = [:], status: String = "success", locationFound: Bool = true) -> ScreenExample {
        let values = defaults.merging(fields) { _, replacement in replacement }
        return ScreenExample(name: name, state: ["current": .bool(current)], events: events, observedSlots: observed, makeLibrary: { log in
            let libraries = LoomLibraries([LoomTelegramLibraries.session, LoomTelegramLibraries.ui])
            libraries.implementSource("session.details") { _, _, update in
                update(sessionModalFixtureDetails(values, sticker: sticker, rgb: rgb, keyPaths: keyPaths,
                                                  locale: log.environment.loomLocale, timeZone: log.environment.loomTimeZone))
                return {}
            }
            for name in ["session.setAcceptance", "session.terminate"] {
                libraries.implementAction(name) { args, call in call.send(args[0].text, [.string(status)]) }
            }
            libraries.implementAction("ui.confirm") { args, call in call.send(args[0].text, []) }
            libraries.implementAction("session.resolveLocation") { args, call in call.send(args[0].text, [.bool(locationFound)]) }
            return libraries
        })
    }
    return [
        ScreenExample(name: "loading", state: ["current": true], functions: ["session.details": .null], events: events, observedSlots: observed),
        example("current", current: true),
        example("one-recolor-path", sticker: "device_safari", keyPaths: ["Layer.Fill 1"], fields: ["official": false]),
        example("many-recolor-paths", sticker: "device_chrome", rgb: 0x35c759, keyPaths: ["Layer.Stroke 1", "Ellipse.Stroke 1"],
                fields: ["secret": true, "calls": false], status: "freshReset"),
        example("unknown-fields", fields: ["device": "", "app": "", "version": "", "platform": "", "system": "", "official": false,
                                           "ip": " ", "country": " ", "region": "\n"], status: "error"),
        example("no-sticker", sticker: nil, fields: ["device": "Xbox", "country": "", "region": ""], status: "cancelled"),
        example("no-color", rgb: nil, fields: ["ip": "", "country": "Canada", "region": ""], locationFound: false),
        example("black", rgb: 0),
        example("long-name", current: true, fields: ["renamedDevice": .string(FixtureDomain.strings[2]),
                                                       "displayName": "Animating", "renamedWhileOpen": true]),
        example("right-to-left", current: true, fields: ["renamedDevice": .string(FixtureDomain.strings[3]),
                                                           "region": .string(FixtureDomain.strings[3]), "renamedWhileOpen": true]),
    ]
}
