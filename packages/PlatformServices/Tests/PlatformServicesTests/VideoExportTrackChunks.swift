@testable import PlatformServices

extension VideoExportTrack {
    var chunks: [(position: Int, sampleCount: Int)] {
        guard let track = Boxes(VideoExportBoxes.movie(tracks: [self])).tracks.first else { return [] }
        let groups = track.table("stsc", width: 3)
        return track.table("stco", width: 1).enumerated().map { index, entry in
            (entry[0], groups.last { $0[0] <= index + 1 }?[1] ?? 0)
        }
    }
}
