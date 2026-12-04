import LoomCore
import LoomTelegram
@testable import RTMPStartFixture

func rtmpStartExamples() -> [ScreenExample] {
    let reference = "sample-reference"
    let serverURL = "rtmps://example.test/live"
    func example(_ name: String, _ response: Value?, url: String = serverURL, key: String = "", hidden: Bool = true) -> ScreenExample {
        ScreenExample(
            name: name,
            state: ["peerId": 4_294_967_300, "hideKey": .bool(hidden)],
            events: ["copyCredential": ["unknown"], "menu": ["stream-key"], "primary": []],
            presentationFunctions: ["rtmp.credential"],
            observedSlots: ["hideKey", "submitted"]
        ) { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("rtmp.credentials") { _, _, update in
                update(rtmpLoading())
                if let response { update(response) }
                return {}
            }
            libraries.implement("rtmp.credential") { args in
                guard args.first?.asString == reference else { return "" }
                switch args.last?.asString {
                case "server-url": return .string(url)
                case "stream-key": return .string(key)
                default: return ""
                }
            }
            return libraries
        }
    }

    return [
        example("loading", nil),
        example("failure", rtmpFailure()),
        example("empty-credentials", rtmpReady(reference: reference, streamKey: ""), url: ""),
        example("one-character", rtmpReady(reference: reference, streamKey: "x"), key: "x"),
        example("odd-length", rtmpReady(reference: reference, streamKey: "abcde"), key: "abcde"),
        example("even-length", rtmpReady(reference: reference, streamKey: "abcd"), key: "abcd"),
        example("long-url-and-unicode-key", rtmpReady(reference: reference, streamKey: "a\u{0301}👨‍👩‍👧‍👦\u{0645}"), url: serverURL + String(repeating: "/path", count: 48), key: "a\u{0301}👨‍👩‍👧‍👦\u{0645}", hidden: false),
    ]
}
