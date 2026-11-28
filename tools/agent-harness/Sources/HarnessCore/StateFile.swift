import Foundation

enum StateFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL?, dates: Bool = false, journal: Journal? = nil) -> T? {
        guard let url, let data = try? Data(contentsOf: url), !data.isEmpty else {
            return nil
        }
        let decoder = JSONDecoder()
        if dates {
            decoder.dateDecodingStrategy = .iso8601
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).\(url.pathExtension)")
            try? FileManager.default.moveItem(at: url, to: aside)
            journal?.log("state", "\(url.lastPathComponent) couldn't be read, so it starts empty; the old file is kept as \(aside.lastPathComponent)")
            return nil
        }
    }
}

final class IdCounter {
    private let url: URL?
    private var last: Int?

    init(beside file: URL?) {
        url = file.map { $0.deletingPathExtension().appendingPathExtension("last-id") }
    }

    func take(after ids: [Int]) -> Int {
        let saved = last ?? url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        let id = max(saved, ids.max() ?? 0) + 1
        last = id
        if let url {
            try? String(id).write(to: url, atomically: true, encoding: .utf8)
        }
        return id
    }
}
