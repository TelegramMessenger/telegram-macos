import ComplicatedReportFixture
import Foundation
import LoomCore

func complicatedReportExamples() -> [ScreenExample] {
    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    let first = ComplicatedReport.Report(string: "First reason", id: Data([0, 255]))
    let nested = optionsPage([first], title: rtl)
    let rows = [
        ComplicatedReport.Report(string: "", id: Data()),
        ComplicatedReport.Report(string: first.string, id: Data([2])),
        ComplicatedReport.Report(string: long, id: Data([3]), inner: nested),
        ComplicatedReport.Report(string: rtl, id: Data([4])),
        first,
    ]
    let many = optionsPage(rows, title: "More reasons")
    let comment = ComplicatedReport(subject: .comment(optional: false, id: Data([0, 192])), title: rtl)
    let pageCases: [(String, ComplicatedReport, ReportFixtureReply, Value)] = [
        ("no-options", optionsPage([], title: ""), .pending, .null),
        ("one-signal-completes", nested, .empty, .null),
        ("one-pending", nested, .pending, .null),
        ("one-server-finished", nested, .result(nil), .null),
        ("many-push-list", many, .result(nested), .string("[Help](https://example.com)")),
        ("many-push-comment", many, .result(comment), .string(rtl)),
    ]
    let examples = pageCases.map { name, page, response, info in
        ScreenExample(name: name, state: ["info": info],
                      events: ["primary": [], "link": ["https://example.com"]],
                      observedSlots: ["choice", "finished"],
                      makeInitialState: { ["page": complicatedReportPage(page), "heading": .string(page.title)] },
                      makeLibrary: { log in
                          complicatedReportFixture(response) { option in
                              log.effect("submission", [
                                  .string(option.id.base64EncodedString()),
                                  .string(option.string),
                                  option.inner.map(complicatedReportPage) ?? .null,
                              ])
                          }
                      })
    }
    let commentCases: [(String, Bool, String)] = [
        ("optional-empty", true, ""),
        ("required-empty", false, ""),
        ("required-rtl", false, rtl),
        ("required-at-limit", false, String(repeating: "\u{1F642}", count: 64)),
        ("required-over-limit", false, String(repeating: "\u{1F642}", count: 65)),
    ]
    let comments = commentCases.map { name, optional, draft in
        let form = ComplicatedReport(subject: .comment(optional: optional, id: Data([0, 192])), title: "Details")
        return ScreenExample(name: name, state: ["comment": .string(draft)],
                             events: ["primary": [], "submit": ["comment"]], observedSlots: ["finished"],
                             makeInitialState: { ["page": complicatedReportPage(form)] },
                             makeLibrary: { _ in complicatedReportFixture(.pending) { _ in } })
    }
    let unknown = ScreenExample(name: "unknown-page",
                                state: ["page": ["kind": "unknown"], "heading": .string(long), "info": .string(rtl)],
                                events: ["primary": []], makeLibrary: { _ in complicatedReportFixture(.pending) { _ in } })
    return examples + comments + [unknown]
}

private func optionsPage(_ options: [ComplicatedReport.Report], title: String) -> ComplicatedReport {
    ComplicatedReport(subject: .list(options), title: title)
}
