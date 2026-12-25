import CallParts
import Foundation
import MediaDecodeXPC
import TelegramCore

final class BroadcastPartReader {
    typealias Part = (file: EngineTempBoxFile, audioDuration: Double?, codecName: String?)
    static let maximumBytes = 32 << 20
    private let client: MediaDecodeClient
    private let queue = DispatchQueue(label: "BroadcastPartReader", qos: .userInitiated)
    private var waiting: [(data: Data, completion: (Part?) -> Void)] = [], isReading = false

    init(client: MediaDecodeClient = .shared) { self.client = client }

    func read(_ data: Data, completion: @escaping (Part?) -> Void) {
        waiting.append((data, completion))
        readNext()
    }

    func stop() { waiting.removeAll() }

    private func readNext() {
        guard !isReading, !waiting.isEmpty else { return }
        let next = waiting.removeFirst()
        isReading = true
        let finish: (Part?) -> Void = { part in
            DispatchQueue.main.async { [self] in
                isReading = false
                next.completion(part)
                readNext()
            }
        }
        queue.async { [self] in
            guard next.data.count <= Self.maximumBytes, let film = CallPartHeader(next.data)?.slice else { return finish(nil) }
            let file = EngineTempBox.shared.tempFile(fileName: "part.mp4")
            try? film.write(to: URL(fileURLWithPath: file.path), options: .atomic)
            time(file, retries: 1, completion: finish)
        }
    }

    private func time(_ file: EngineTempBoxFile, retries: Int, completion: @escaping (Part?) -> Void) {
        client.timing(path: file.path) { [self] result in
            switch result {
            case let .success(timing): completion((file, timing.audio.map { max(0, $0.duration - $0.start) }, timing.videoCodecName))
            case .failure(.interrupted) where retries > 0: time(file, retries: retries - 1, completion: completion)
            case .failure:
                EngineTempBox.shared.dispose(file)
                completion(nil)
            }
        }
    }
}
