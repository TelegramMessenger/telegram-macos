import LoomCore
import PeerInfoEditFixture

func peerinfoeditExamples() -> [ScreenExample] {
    PeerEditExample.allCases.map { example in
        ScreenExample(name: example.rawValue, functions: ["motion.reduced": false],
                      events: ["input": example.input, "shake": ["c7/title"]]) { _ in
            example.library(longName: FixtureDomain.strings[2], rtl: FixtureDomain.strings[3])
        }
    }
}
