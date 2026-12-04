import Foundation
@testable import InstantPageFixture
import LoomCore

func instantPageExamples() -> [ScreenExample] {
    let functions: [String: Value] = [
        "instantPage.syncViewport": 320, "instantPage.audio": .null,
        "instantPage.mediaStatus": [:], "time.tick": 0, "instantPage.parseLink": [:]
    ]
    func example(_ name: String, rtl: Bool = false, block: @escaping (InstantPageDocumentBuilder) -> Value) -> ScreenExample {
        ScreenExample(name: name, functions: functions, presentationQueries: ["instantPage.containsRTL"]) { log in
            let builder = InstantPageDocumentBuilder(locale: log.environment.loomLocale, timeZone: log.environment.loomTimeZone)
            return builder.library(block: block(builder), rtl: rtl)
        }
    }
    let date = Int32(FixtureDomain.yearBoundary[1].timeIntervalSince1970)
    let rightToLeft = FixtureDomain.strings[3]
    let rows: [(String, ArticleInput, Bool)] = [
        ("author-and-date", ArticleInput(author: "Ada", date: date, description: "Unused"), false),
        ("author-only", ArticleInput(author: "Ada", description: "Unused"), false),
        ("date-only", ArticleInput(date: 0, description: "Unused"), false),
        ("description", ArticleInput(description: "About the article"), false),
        ("no-description", ArticleInput(), false),
        ("empty-author", ArticleInput(author: "", description: "Unused"), false),
        ("empty-author-and-date", ArticleInput(author: "", date: date), false),
        ("rtl-author", ArticleInput(author: rightToLeft, date: date), false),
        ("rtl-description", ArticleInput(description: rightToLeft), false),
        ("rtl-title", ArticleInput(title: rightToLeft, author: "Ada"), false),
        ("rtl-page", ArticleInput(author: "Ada", date: date), true),
    ]
    return rows.map { name, article, rtl in
        example(name, rtl: rtl) { $0.related(article, pageRTL: rtl) }
    } + FixtureDomain.booleans.map { blocked in
        example(blocked ? "blocked-embed" : "allowed-embed") { $0.embed(blockWebEmbeds: blocked) }
    }
}
