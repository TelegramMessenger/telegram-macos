import BroadcastPlayback
import Foundation
import MediaPlayerCore
import TelegramCore

final class BroadcastStreamPlayerSource {
    private let show: ([MediaPart]) -> Void
    private var parts: [UInt64: BroadcastPartReader.Part] = [:]

    init(show: @escaping ([MediaPart]) -> Void) {
        self.show = show
    }

    deinit { self.parts.values.forEach { EngineTempBox.shared.dispose($0.file) } }

    func add(_ part: BroadcastPartReader.Part, id: UInt64) { self.parts[id] = part }

    func publish(_ films: [BroadcastFilm]) {
        self.show(films.compactMap { film in
            self.parts[film.id].map { MediaPart(startTime: film.start, endTime: film.end, file: $0.file, codecName: $0.codecName, offsetTime: film.sound) }
        })
    }

    func remove(_ id: UInt64) {
        guard let part = self.parts.removeValue(forKey: id) else { return }
        DispatchQueue.main.async { EngineTempBox.shared.dispose(part.file) }
    }
}
