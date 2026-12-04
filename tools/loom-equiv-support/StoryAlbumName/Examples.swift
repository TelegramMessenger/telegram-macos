import LoomCore
@testable import StoryAlbumNameFixture

func storyAlbumNameExamples() -> [ScreenExample] {
    [false, true].flatMap { rename in
        ["", "Trips"].map { name in
            let state = StoryAlbumNamePrompt.state(rename ? StoryAlbumNamePrompt.rename : StoryAlbumNamePrompt.create, text: name, background: "card")
            return ScreenExample(name: "\(rename ? "rename" : "create")-\(name)", state: state, events: ["submit": ["name"]])
        }
    }
}
