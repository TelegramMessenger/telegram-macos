import AppKit
import QuartzCore
import LoomCore

enum NewsDocumentMemory {
    private struct Bundled {
        let id: String
        let data: Data
    }

    static func run() -> Bool {
        let root = Bundle.main.bundleURL
        let bundles = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var documents: [Bundled] = []
        for bundle in bundles where bundle.pathExtension == "bundle" {
            let folder = bundle.appendingPathComponent("Contents/Resources/Loom")
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "loomb" {
                if let data = try? Data(contentsOf: file) {
                    documents.append(Bundled(id: file.deletingPathExtension().lastPathComponent, data: data))
                }
            }
        }
        guard !documents.isEmpty else {
            print("news-docs: no bundled documents beside \(root.path)")
            return false
        }
        documents.sort { $0.data.count > $1.data.count }
        var held: [Document] = []
        let copies = 4
        for document in documents.prefix(8) {
            _ = try? Document(data: document.data, limits: .bundled)
            let before = NewsGateFootprint.megabytes()
            var times: [Double] = []
            for _ in 0 ..< copies {
                let started = CACurrentMediaTime()
                guard let decoded = try? Document(data: document.data, limits: .bundled) else { break }
                times.append((CACurrentMediaTime() - started) * 1000)
                held.append(decoded)
            }
            guard !times.isEmpty else {
                print("news-docs \(document.id) does not decode")
                continue
            }
            let perCopy = (NewsGateFootprint.megabytes() - before) / Double(times.count)
            print(String(format: "news-docs %@ encodedKB=%.0f decodedMB=%.2f ratio=%.1f decodeMs=%.1f", document.id, Double(document.data.count) / 1024, perCopy, perCopy * 1_048_576 / Double(document.data.count), times.sorted()[times.count / 2]))
        }
        let before = NewsGateFootprint.megabytes()
        var encoded = 0
        var decodedCount = 0
        for document in documents {
            if let decoded = try? Document(data: document.data, limits: .bundled) {
                held.append(decoded)
                encoded += document.data.count
                decodedCount += 1
            }
        }
        let total = NewsGateFootprint.megabytes() - before
        print(String(format: "news-docs all documents=%d encodedMB=%.2f decodedMB=%.2f ratio=%.1f", decodedCount, Double(encoded) / 1_048_576, total, total * 1_048_576 / Double(max(encoded, 1))))
        print("news-docs held \(held.count)")
        return true
    }
}
