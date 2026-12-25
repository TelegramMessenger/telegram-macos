import Foundation
import HLSPlayback
import TelegramCore

public struct HLSNativeQualityFile {
    public let level: Int
    public let file: FileMediaReference
    public let playlistFile: FileMediaReference
    public let size: Int64

    public init(level: Int, file: FileMediaReference, playlistFile: FileMediaReference, size: Int64) {
        self.level = level
        self.file = file
        self.playlistFile = playlistFile
        self.size = size
    }
}

public func hlsNativeQualities(file: FileMediaReference) -> (levels: [HLSLevel], files: [HLSNativeQualityFile])? {
    guard let qualitySet = HLSQualitySet(baseFile: file) else {
        return nil
    }
    var candidates: [(level: HLSLevel, file: FileMediaReference, playlist: FileMediaReference, size: Int64)] = []
    for (key, qualityFile) in qualitySet.qualityFiles {
        guard let playlistFile = qualitySet.playlistFiles[key], let size = qualityFile.media.size, size > 0 else {
            continue
        }
        let dimensions = qualityFile.media.dimensions?.size ?? CGSize(width: 1280.0, height: 720.0)
        let bandwidth: Int
        if let duration = qualityFile.media.duration ?? file.media.duration, duration > 0.0 {
            bandwidth = Int(Double(size) / duration) * 8
        } else {
            bandwidth = 1_000_000
        }
        let level = HLSLevel(key: key, width: Int(dimensions.width), height: Int(dimensions.height), bandwidth: bandwidth)
        candidates.append((level, qualityFile, playlistFile, size))
    }
    if candidates.isEmpty {
        return nil
    }
    let levels = HLSLevels.sorted(candidates.map(\.level))
    var files: [HLSNativeQualityFile] = []
    for (index, level) in levels.enumerated() {
        guard let candidate = candidates.first(where: { $0.level == level }) else {
            return nil
        }
        files.append(HLSNativeQualityFile(level: index, file: candidate.file, playlistFile: candidate.playlist, size: candidate.size))
    }
    return (levels, files)
}

public func roundToStandardQuality(size: Int) -> Int {
    [360, 480, 720, 1080, 1440, 2160].min(by: { abs($0 - size) < abs($1 - size) }) ?? size
}
