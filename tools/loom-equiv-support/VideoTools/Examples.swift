import LoomCore
@testable import VideoToolsFixture

func videoToolsExamples() -> [ScreenExample] {
    let tools = VideoToolsPresenter.value([.exposure: -30, .warmth: 25])
    let tint = VideoToolsPresenter.value(EditVideoTint(shadowsColor: 0xff4d4d, highlightsColor: 0x2e8bc8))
    return ["tools", "tint"].map { tab in
        ScreenExample(name: tab, state: [
            "tab": .string(tab), "tools": tools, "initialTools": tools, "tint": tint, "initialTint": tint,
        ], events: ["preview": [true], "done": [], "cancel": []]) { _ in
            VideoToolsPresenter.libraries()
        }
    }
}
