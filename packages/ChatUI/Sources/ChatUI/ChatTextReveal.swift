import Cocoa
import QuartzCore
import TGUIKit

struct ChatTextRevealSchedule {
    struct Segment {
        let time: Double
        let from: Double
        var to: Double
        let speed: Double

        func head(at time: Double) -> Double {
            return min(to, from + max(0, time - self.time) * speed)
        }

        func time(of index: Double) -> Double {
            return self.time + (index - from) / speed
        }

        var endTime: Double {
            return time(of: to)
        }
    }

    static let fadeDuration: Double = 0.32
    static let baseSpeed: Double = 80
    static let maxLag: Double = 0.25

    private(set) var opaque: Double = 0
    private(set) var segments: [Segment] = []
    private(set) var length: Double = 0

    func head(at time: Double) -> Double {
        return segments.last?.head(at: time) ?? opaque
    }

    func isFinished(at time: Double) -> Bool {
        guard let last = segments.last else {
            return true
        }
        return last.head(at: time) >= length && time >= last.endTime + Self.fadeDuration
    }

    func alpha(_ index: Double, at time: Double) -> CGFloat {
        if index < opaque {
            return 1
        }
        if index >= head(at: time) {
            return 0
        }
        for segment in segments.reversed() where index >= segment.from && index < segment.to {
            return CGFloat(min(1, max(0, (time - segment.time(of: index)) / Self.fadeDuration)))
        }
        return 1
    }

    func breakpoints(in range: ClosedRange<Double>, at time: Double) -> [Double] {
        var result: [Double] = [range.lowerBound, range.upperBound, opaque, head(at: time)]
        for segment in segments {
            result.append(segment.from)
            result.append(segment.to)
            result.append(segment.from + (time - Self.fadeDuration - segment.time) * segment.speed)
        }
        return result.filter { range.contains($0) }.sorted()
    }

    mutating func update(prefix: Int, length: Int, at time: Double) {
        let prefix = Double(prefix)
        var head = self.head(at: time)
        if prefix < head {
            head = prefix
            segments.removeAll(where: { $0.from >= prefix })
            opaque = min(opaque, prefix)
        }
        if var last = segments.popLast() {
            last.to = min(last.to, max(last.from, head))
            if last.to > last.from {
                segments.append(last)
            }
        }
        self.length = Double(length)
        let gap = self.length - head
        if gap > 0 {
            segments.append(Segment(time: time, from: head, to: self.length, speed: max(Self.baseSpeed, gap / Self.maxLag)))
        }
        while let first = segments.first, segments.count > 1, first.endTime + Self.fadeDuration < time {
            opaque = max(opaque, first.to)
            segments.removeFirst()
        }
    }
}

final class ChatTextReveal {
    private struct Entry {
        var text: String
        var schedule: ChatTextRevealSchedule
        var order: Int
    }

    private static let capacity = 32
    private static let lock = NSLock()
    private static var entries: [AnyHashable: Entry] = [:]
    private static var order = 0

    static func begin(_ id: AnyHashable) {
        lock.lock()
        defer { lock.unlock() }
        if entries[id] == nil {
            order += 1
            entries[id] = Entry(text: "", schedule: ChatTextRevealSchedule(), order: order)
            trim()
        }
    }

    static func update(_ id: AnyHashable, text: String, at time: Double = CACurrentMediaTime()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[id] else {
            return false
        }
        if entry.text != text {
            var prefix = 0
            for (lhs, rhs) in zip(entry.text.utf16, text.utf16) {
                if lhs != rhs {
                    break
                }
                prefix += 1
            }
            entry.schedule.update(prefix: prefix, length: text.utf16.count, at: time)
            entry.text = text
            order += 1
            entry.order = order
            entries[id] = entry
        }
        return true
    }

    static func schedule(_ id: AnyHashable) -> ChatTextRevealSchedule? {
        lock.lock()
        defer { lock.unlock() }
        return entries[id]?.schedule
    }

    private static func trim() {
        guard entries.count > capacity else {
            return
        }
        let now = CACurrentMediaTime()
        let removable = entries.filter { $0.value.schedule.isFinished(at: now) }.sorted { $0.value.order < $1.value.order }
        for (key, _) in removable.prefix(entries.count - capacity) {
            entries.removeValue(forKey: key)
        }
    }
}

final class ChatTextRevealMask {
    struct Block {
        let frame: NSRect
        let layout: TextViewLayout
        let location: Int
    }

    private let container = CALayer()
    private let solid = CALayer()
    private var bands: [CAGradientLayer] = []
    private let outset: CGFloat = 20

    init() {
        container.anchorPoint = .zero
        solid.anchorPoint = .zero
        solid.backgroundColor = NSColor.black.cgColor
        container.addSublayer(solid)
    }

    var layer: CALayer {
        return container
    }

    func update(blocks: [Block], size: NSSize, schedule: ChatTextRevealSchedule, at time: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        container.frame = NSRect(origin: .zero, size: size)
        let minX = -outset
        let width = size.width + outset * 2
        var solidBottom: CGFloat = -outset
        var used = 0
        var reachedHead = false
        outer: for (blockIndex, block) in blocks.enumerated() {
            let lines = block.layout.lines
            for (lineIndex, line) in lines.enumerated() {
                let start = Double(block.location + line.range.location)
                let end = Double(block.location + line.range.location + line.range.length)
                let top = lineIndex == 0 ? block.frame.minY : block.frame.minY + bottom(of: lines[lineIndex - 1])
                var bandBottom = lineIndex == lines.count - 1 ? block.frame.maxY : block.frame.minY + bottom(of: line)
                if blockIndex == blocks.count - 1, lineIndex == lines.count - 1 {
                    bandBottom = max(bandBottom, size.height) + outset
                }
                if schedule.alpha(start, at: time) <= 0 && start < end {
                    break outer
                }
                let fullyOpaque = schedule.alpha(max(start, end - 1), at: time) >= 1
                if fullyOpaque && !reachedHead {
                    solidBottom = bandBottom
                    continue
                }
                reachedHead = true
                let band = self.band(at: used)
                used += 1
                band.frame = NSRect(x: minX, y: top, width: width, height: max(0, bandBottom - top))
                let penOffset = line.penFlush > 0 ? CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(block.layout.layoutSize.width))) : 0
                let points = schedule.breakpoints(in: start ... max(start, end), at: time).map { index -> (CGFloat, CGFloat) in
                    let local = index - Double(block.location)
                    return (block.frame.minX + penOffset + x(of: local, in: line), schedule.alpha(min(index, end - 0.5), at: time))
                }.sorted { $0.0 < $1.0 }
                var locations: [NSNumber] = []
                var colors: [CGColor] = []
                if let first = points.first {
                    locations.append(0)
                    colors.append(NSColor.black.withAlphaComponent(first.1).cgColor)
                }
                for point in points {
                    let location = min(1, max(0, (point.0 - minX) / width))
                    locations.append(NSNumber(value: Double(location)))
                    colors.append(NSColor.black.withAlphaComponent(point.1).cgColor)
                }
                if let last = points.last {
                    locations.append(1)
                    colors.append(NSColor.black.withAlphaComponent(last.1).cgColor)
                }
                band.locations = locations
                band.colors = colors
            }
        }
        solid.frame = NSRect(x: minX, y: -outset, width: width, height: max(0, solidBottom + outset))
        for band in bands.dropFirst(used) {
            band.isHidden = true
        }
    }

    private func band(at index: Int) -> CAGradientLayer {
        if index < bands.count {
            bands[index].isHidden = false
            return bands[index]
        }
        let band = CAGradientLayer()
        band.anchorPoint = .zero
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        bands.append(band)
        container.addSublayer(band)
        return band
    }

    private func bottom(of line: TextViewLine) -> CGFloat {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(line.line, &ascent, &descent, &leading)
        return line.frame.minY + ceil(descent)
    }

    private func x(of index: Double, in line: TextViewLine) -> CGFloat {
        let lower = Int(floor(index))
        let fraction = CGFloat(index - Double(lower))
        let left = CTLineGetOffsetForStringIndex(line.line, lower, nil)
        guard fraction > 0 else {
            return line.frame.minX + left
        }
        let right = CTLineGetOffsetForStringIndex(line.line, lower + 1, nil)
        return line.frame.minX + left + (right - left) * fraction
    }
}
