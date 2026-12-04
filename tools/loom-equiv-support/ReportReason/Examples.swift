import LoomCore
import ReportReasonFixture

func reportReasonExamples() -> [ScreenExample] {
    let answers: [(String, Value)] = [
        ("cancel-details", .null),
        ("empty-details", ""),
        ("rtl-details", .string(FixtureDomain.strings[3])),
        ("long-details", .string(String(FixtureDomain.strings[2].prefix(128)))),
    ]
    let examples = answers.map { name, answer in
        ScreenExample(name: name, events: ["primary": []], makeLibrary: { reportReasonLibrary($0, answer: answer) })
    }
    return examples + ["", "irrelevantLocation", FixtureDomain.strings[2], FixtureDomain.strings[3]].enumerated().map { index, reason in
        ScreenExample(name: "unsupported-reason-\(index)", events: ["pick": [.string(reason)]],
                      makeLibrary: { reportReasonLibrary($0, answer: .null) })
    }
}

private func reportReasonLibrary(_ log: ScreenObservations, answer: Value) -> LoomLibraries {
    reportReasonFixture(open: { id, comment, complete in
        log.effect("open-details", [.string(id), comment])
        if answer != .null {
            log.finish = { complete(answer) }
        }
    }, select: { reason, comment in
        log.effect("selection", [.string(reason), .string(comment)])
    })
}
