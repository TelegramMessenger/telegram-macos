import LoomCore
import TranslateFixture

func translateExamples() -> [ScreenExample] {
    TranslateExample.allCases.map { example in
        ScreenExample(name: example.rawValue,
                      state: ["usesStandaloneOriginalReveal": .bool(example == .standaloneAuto || example == .standaloneNamed)],
                      events: ["primary": []]) { _ in example.library() }
    }
}
