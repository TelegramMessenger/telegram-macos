import Foundation
import SwiftSignalKit

struct EmojiKeywordSearchEntry {
    let keyword: String
    let emoticons: [String]
}

func normalizedEmojiKeywordQuery(_ query: String) -> String {
    query.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
}

func searchEmojiKeywordMatches(query: String, languageCodes: [String], completeMatch: Bool, search: @escaping (String, String, Bool) -> Signal<[EmojiKeywordSearchEntry], NoError>) -> Signal<[String], NoError> {
    let query = normalizedEmojiKeywordQuery(query)
    guard !query.isEmpty else { return .single([]) }
    var seenLanguages = Set<String>()
    let languages = languageCodes.filter {
        let key = $0.lowercased().replacingOccurrences(of: "_", with: "-")
        return !key.isEmpty && key != "emoji" && seenLanguages.insert(key).inserted
    }
    let local: Signal<[[EmojiKeywordSearchEntry]], NoError> = languages.isEmpty ? .single([]) : combineLatest(languages.map { search($0, query, completeMatch) })
    let entries = local |> mapToSignal { results -> Signal<[[EmojiKeywordSearchEntry]], NoError> in
        if languages.contains(where: { $0.lowercased().hasPrefix("en") }) { return .single(results) }
        let english = search("en-US", query, completeMatch || query.count < 3) |> map { results + [$0] }
        let immediate = Signal.single(results) |> then(english)
        return results.allSatisfy(\.isEmpty) ? (english |> timeout(2.0, queue: .concurrentDefaultQueue(), alternate: immediate)) : immediate
    }
    return entries |> map { groups in
        var seen = Set<String>()
        return groups.joined().flatMap { entry -> [String] in
            if completeMatch && normalizedEmojiKeywordQuery(entry.keyword) != query { return [] }
            return entry.emoticons.filter { seen.insert($0).inserted }
        }
    } |> distinctUntilChanged
}
