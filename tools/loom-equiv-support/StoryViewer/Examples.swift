import LoomCore
@testable import StoryViewerFixture

func storyViewerExamples() -> [ScreenExample] {
    let user = Peer(compactDisplayTitle: "Ada", isChannel: false)
    let channel = Peer(compactDisplayTitle: "Channel", isChannel: true)
    let examples: [(String, StoryTooltipSource)] = [
        ("message", .text), ("reaction", .reaction(0)), ("multiple", .media([TelegramMediaImage(), TelegramMediaImage()])),
        ("empty", .media([])), ("photo", .media([TelegramMediaImage()])), ("file", .media([TelegramMediaFile()])),
        ("sticker", .media([TelegramMediaFile(isSticker: true)])), ("gif", .media([TelegramMediaFile(isVideo: true, isAnimated: true)])),
        ("video", .media([TelegramMediaFile(isVideo: true)])), ("audio", .media([TelegramMediaFile(isMusic: true)])),
        ("saved", .addedToProfile(user)), ("saved-channel", .addedToProfile(channel)),
        ("removed", .removedFromProfile(user)), ("removed-channel", .removedFromProfile(channel)), ("link", .linkCopied),
        ("custom", .tooltip("Wait [here](premium).", .menu_clear_history)),
    ]
    func example(_ name: String, _ configure: (ViewerFixture) -> Void) -> ScreenExample {
        let viewer = ViewerFixture()
        configure(viewer)
        let state: Value = [
            "ready": true, "viewportWidth": 900, "viewportHeight": 700, "contentWidth": 360, "storyBottom": 610,
            "hasNextGroup": true, "hasPrevGroup": true, "prevPreview": viewer.preview(), "nextPreview": viewer.preview(),
            "tooltip": viewer.tooltip(),
        ]
        return ScreenExample(name: name, functions: ["storyViewer.state": state])
    }
    return examples.map { name, source in example(name) { $0.showTooltip(source) } }
        + ["archive", "unarchive", "premium", "activate", "active", "noViews", "friends", "contacts", "selected"].map { name in
            example(name) { $0.notice(name) }
        }
}
