import Foundation
import TelegramCore
import Postbox

public extension TelegramMediaFile {
    var videoSize:NSSize {
        for case let .Video(_, size, _, _, _, _, _) in attributes { return size.size }
        return NSZeroSize
    }
    
    var isStreamable: Bool {
        for case let .Video(_, _, flags, _, _, _, _) in attributes { return flags.contains(.supportsStreaming) }
        return true
    }
    
    var videoMessageLayout: (shape: TelegramMediaVideoDisplayMetadata.Shape, aspect: CGFloat, events: [TelegramMediaVideoDisplayMetadata.Event])? {
        for case let .Video(_, size, flags, _, _, _, metadata) in attributes where flags.contains(.instantRoundVideo) {
            guard let events = metadata?.events, events.count <= 1024, let first = events.first, first.pts == 0,
                  case let .trackMap(primary, secondary) = first.data, size.height > 0, size.width >= size.height,
                  Int64(size.width) <= 2 * Int64(size.height), secondary != nil || size.width == size.height else { return nil }
            let rect = secondary.flatMap { $0.w > primary.w ? $0 : nil } ?? primary
            let side = Int64(size.height) * 10
            guard rect.w > 0, rect.w == rect.h, rect.x >= 0, rect.y >= 0,
                  Int64(max(rect.x, rect.y)) + Int64(rect.w) <= side,
                  abs(Int64(rect.w) * 6 - side * 5) <= 60 else { return nil }
            if let secondary {
                let small = primary == rect ? secondary : primary
                guard small.w == small.h, small.w > 0, small.x >= side, small.y >= 0,
                      Int64(small.x) + Int64(small.w) <= Int64(size.width) * 10,
                      Int64(small.y) + Int64(small.h) <= side, Int64(small.w) * 8 >= side else { return nil }
            }
            for (prior, next) in zip(events, events.dropFirst()) {
                guard prior.pts <= next.pts else { return nil }
                if case let .trackMap(a, b) = next.data, !(a == primary && b == secondary || a == secondary && b == primary) { return nil }
            }
            let aspect = CGFloat(size.width) / CGFloat(size.height)
            for event in events.prefix(while: { $0.pts == 0 }).reversed() {
                if case let .shape(shape) = event.data { return (shape, aspect, events) }
            }
            return (.circle, aspect, events)
        }
        return nil
    }

    var imageSize:NSSize {
        for case let .ImageSize(size) in attributes { return size.size }
        return NSZeroSize
    }
    
    var videoDuration: Double {
        for case let .Video(duration,_, _, _, _, _, _) in attributes { return duration }
        return 0
    }
}
