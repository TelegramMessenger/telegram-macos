import Foundation

package struct LottieFrameIndex: Encodable {
    package struct Entry: Encodable {
        package let offset: Int
        package let length: Int
        var finished: Bool
    }

    package var dest: [Int: Entry] = [:]
    package var fps: Int32 = 0
    package var startFrame: Int32 = 0
    package var endFrame: Int32 = 0

    package init() {}

    package static func decode(_ data: Data, frameSize: Int) -> Self? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let frames = root["dest"] as? [String: Any], let fps = root["fps"] as? Int32,
              let start = root["startFrame"] as? Int32, let end = root["endFrame"] as? Int32 else { return nil }
        var index = Self()
        index.fps = fps
        index.startFrame = start
        index.endFrame = end
        index.dest.reserveCapacity(frames.count)
        for (key, value) in frames {
            guard let frame = Int(key), let fields = value as? [String: Any],
                  let offset = fields["offset"] as? Int, offset >= 0,
                  let length = fields["length"] as? Int, length > 0, length <= frameSize, offset <= Int.max - length,
                  let finished = fields["finished"] as? Bool else { return nil }
            index.record(frame, offset: offset, length: length, finished: finished)
        }
        return index
    }

    package mutating func record(_ frame: Int, offset: Int, length: Int, finished: Bool) {
        dest[frame] = Entry(offset: offset, length: length, finished: finished)
    }

    package var isComplete: Bool {
        get { !dest.isEmpty && dest.values.allSatisfy(\.finished) }
        set { for frame in dest.keys { dest[frame]?.finished = newValue } }
    }
}
