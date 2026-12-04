@testable import ChannelIntroFixture

func channelIntroExamples() -> [ScreenExample] {
    [
        ScreenExample(name: "continue", events: ["done": []], makeLibrary: { log in
            ChannelIntroLoomLibrary.make { [weak log] in
                log?.effect("onNext", [])
            }
        }),
        ScreenExample(name: "no-continuation", events: ["done": []], makeLibrary: { _ in
            ChannelIntroLoomLibrary.make {}
        }),
    ]
}
