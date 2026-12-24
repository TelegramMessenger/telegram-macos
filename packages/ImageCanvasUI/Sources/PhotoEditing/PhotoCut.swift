import Foundation

public struct PhotoCut: Equatable, Sendable {
    public enum Turn: String, Sendable { case right, down, left }

    public let columns: Int
    public let rows: Int
    private let width: Int
    private let height: Int
    private let turn: Turn?
    private let isMirrored: Bool
    private let x: Int
    private let y: Int

    public init?(width: Int, height: Int, turn: Turn? = nil, isMirrored: Bool = false, crop: CGRect? = nil) {
        let row = width.multipliedReportingOverflow(by: 4)
        guard width > 0, height > 0, !row.overflow, !row.partialValue.multipliedReportingOverflow(by: height).overflow else { return nil }
        let full = turn == .right || turn == .left ? (columns: height, rows: width) : (columns: width, rows: height)
        let part = (crop ?? CGRect(x: 0, y: 0, width: full.columns, height: full.rows)).integral
        guard let x = Int(exactly: part.origin.x), let y = Int(exactly: part.origin.y),
              let columns = Int(exactly: part.size.width), let rows = Int(exactly: part.size.height),
              (1 ... full.columns).contains(columns), (1 ... full.rows).contains(rows),
              (0 ... full.columns - columns).contains(x), (0 ... full.rows - rows).contains(y) else { return nil }
        (self.width, self.height, self.turn, self.isMirrored) = (width, height, turn, isMirrored)
        (self.x, self.y, self.columns, self.rows) = (x, y, columns, rows)
    }

    public var fullSize: CGSize { Self.size(CGSize(width: width, height: height), turned: turn) }

    public var transform: AffineTransform {
        let (cosine, sine): (CGFloat, CGFloat) = turn == .right ? (0, 1) : turn == .left ? (0, -1) : turn == .down ? (-1, 0) : (1, 0)
        let mirror: CGFloat = isMirrored ? -1 : 1, width = CGFloat(width), height = CGFloat(height), full = fullSize
        return AffineTransform(m11: cosine * mirror, m12: sine, m21: -sine * mirror, m22: cosine,
                               tX: (full.width - mirror * (cosine * width - sine * height)) / 2,
                               tY: (full.height - sine * width - cosine * height) / 2)
    }

    public var frame: CGRect {
        CGRect(x: CGFloat(x), y: fullSize.height - CGFloat(y + rows), width: CGFloat(columns), height: CGFloat(rows))
    }

    public func pixels(_ source: [UInt8]) -> [UInt8]? {
        guard source.count == width * height * 4 else { return nil }
        let start = place(x, y), across = place(x + 1, y) - start, down = place(x, y + 1) - start
        var part: [UInt8] = []
        part.reserveCapacity(columns * rows * 4)
        for row in 0 ..< rows {
            var pixel = start + row * down
            for _ in 0 ..< columns {
                part.append(source[pixel])
                part.append(source[pixel + 1])
                part.append(source[pixel + 2])
                part.append(source[pixel + 3])
                pixel += across
            }
        }
        return part
    }

    private func place(_ x: Int, _ y: Int) -> Int {
        let x = isMirrored ? (turn == .right || turn == .left ? height : width) - 1 - x : x
        switch turn {
        case .right: return (x * width + width - 1 - y) * 4
        case .down: return ((height - 1 - y) * width + width - 1 - x) * 4
        case .left: return ((height - 1 - x) * width + y) * 4
        case nil: return (y * width + x) * 4
        }
    }

    public static func size(_ size: CGSize, turned turn: Turn?) -> CGSize {
        turn == .right || turn == .left ? CGSize(width: size.height, height: size.width) : size
    }

    public static func crop(_ selection: CGRect, from selectedSize: CGSize, to size: CGSize) -> CGRect? {
        let values = [selection.minX, selection.minY, selection.width, selection.height, selectedSize.width, selectedSize.height, size.width, size.height]
        guard values.allSatisfy(\.isFinite), selection.width > 0, selection.height > 0,
              selectedSize.width > 0, selectedSize.height > 0, size.width > 0, size.height > 0 else { return nil }
        let scaleX = size.width / selectedSize.width, scaleY = size.height / selectedSize.height
        let scaled = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
        guard [scaled.minX, scaled.minY, scaled.maxX, scaled.maxY].allSatisfy(\.isFinite) else { return nil }
        let clipped = scaled.intersection(CGRect(origin: .zero, size: size))
        return clipped.isNull || clipped.isEmpty ? nil : clipped
    }
}
