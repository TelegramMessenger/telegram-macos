import Foundation

private struct GroupedLayoutAttempt {
    let lineCounts:[Int]
    let heights:[CGFloat]
}

public struct ChatAlbumGrid {
    public struct Corners: OptionSet, Hashable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let topLeft = Corners(rawValue: 1)
        public static let topRight = Corners(rawValue: 2)
        public static let bottomLeft = Corners(rawValue: 4)
        public static let bottomRight = Corners(rawValue: 8)
        static let top: Corners = [.topLeft, .topRight]
        static let bottom: Corners = [.bottomLeft, .bottomRight]
    }

    public struct Cell {
        public let aspectRatio: CGFloat
        public var layoutFrame = CGRect()
        public var corners: Corners = []

        public var imageFrame: CGRect {
            let frame = layoutFrame.size
            let dx: CGFloat = min(0, frame.width - frame.height * aspectRatio) / 2
            let dy: CGFloat = min(0, frame.height - frame.width / aspectRatio) / 2
            return CGRect(origin: CGPoint(x: dx, y: dy), size: CGSize(width: frame.width - 2 * dx, height: frame.height - 2 * dy))
        }

        public init(size: CGSize, preview: Bool) {
            let ratio = size.width / size.height
            aspectRatio = preview || !ratio.isFinite || ratio <= 0 ? 1 : ratio
        }
    }

    private static func isSquare(_ ratio: CGFloat) -> Bool {
        !(ratio > 1.2 || ratio < 0.8)
    }

    public static func batches<Item>(_ items: [Item], joined: (Item, Item) -> Bool) -> [Range<Int>] {
        var result: [Range<Int>] = [], start = 0
        while start < items.count {
            var end = start + 1
            while end < items.count, end - start < 10, joined(items[start], items[end]) { end += 1 }
            result.append(start ..< end)
            start = end
        }
        return result
    }

    public let cells: [Cell]
    public let size: CGSize

    public init(sizes: [CGSize], maxSize: CGSize, spacing: CGFloat, minWidth minimumWidth: CGFloat = 0, preview: Bool = false, scale: CGFloat) {
        if sizes.isEmpty {
            cells = []
            size = CGSize()
            return
        }
        var photos = sizes.map { Cell(size: $0, preview: preview) }
        func place(_ index: Int, x: CGFloat = 0, y: CGFloat = 0, width: CGFloat, height: CGFloat, corners: Corners) {
            let origin = CGPoint(x: x + min(0, width), y: y + min(0, height))
            photos[index].layoutFrame = CGRect(origin: origin, size: CGSize(width: abs(width), height: abs(height)))
            photos[index].corners = corners
        }

        if sizes.count == 1 {
            place(0, width: sizes[0].width, height: sizes[0].height, corners: [])
        } else {
            var averageAspectRatio: CGFloat = 1
            var forceCalc = false
            for photo in photos {
                averageAspectRatio += photo.aspectRatio
                forceCalc = forceCalc || photo.aspectRatio > 2
            }
            averageAspectRatio /= CGFloat(photos.count)
            let firstRatio = photos[0].aspectRatio

            let minWidth: CGFloat = 70
            let maxAspectRatio = maxSize.width / maxSize.height

            if !forceCalc {
                if photos.count == 2 {
                    let secondRatio = photos[1].aspectRatio
                    let bothWide = firstRatio > 1.2 && secondRatio > 1.2
                    let bothSquare = Self.isSquare(firstRatio) && Self.isSquare(secondRatio)
                    if bothWide && averageAspectRatio > 1.4 * maxAspectRatio && photos[1].aspectRatio - photos[0].aspectRatio < 0.2 {
                        let width: CGFloat = maxSize.width
                        let height:CGFloat = min(width / photos[0].aspectRatio, min(width / photos[1].aspectRatio, (maxSize.height - spacing) / 2.0))

                        place(0, width: width, height: height, corners: .top)

                        place(1, y: height + spacing, width: width, height: height, corners: .bottom)
                    } else if bothWide || bothSquare {
                        let width = (maxSize.width - spacing) / 2
                        let height = min(width / firstRatio, min(width / secondRatio, maxSize.height))
                        place(0, width: width, height: height, corners: [.topLeft, .bottomLeft])
                        place(1, x: width + spacing, width: width, height: height, corners: [.topRight, .bottomRight])
                    } else {
                        let firstWidth = (maxSize.width - spacing) / secondRatio / (1 / firstRatio + 1 / secondRatio)
                        let secondWidth = maxSize.width - firstWidth - spacing
                        let height = min(maxSize.height, min(firstWidth / firstRatio, secondWidth / secondRatio))
                        place(0, width: firstWidth, height: height, corners: [.topLeft, .bottomLeft])
                        place(1, x: firstWidth + spacing, width: secondWidth, height: height, corners: [.topRight, .bottomRight])
                    }
                } else if photos.count == 3 {
                    if firstRatio < 0.8 {
                        let thirdHeight = min((maxSize.height - spacing) * 0.5, round(photos[1].aspectRatio * (maxSize.width - spacing) / (photos[2].aspectRatio + photos[1].aspectRatio)))
                        let secondHeight = maxSize.height - thirdHeight - spacing
                        let rightWidth = max(minWidth, min((maxSize.width - spacing) * 0.5, round(min(thirdHeight * photos[2].aspectRatio, secondHeight * photos[1].aspectRatio))))

                        let leftWidth = round(min(maxSize.height * photos[0].aspectRatio, (maxSize.width - spacing - rightWidth)))
                        place(0, width: leftWidth, height: maxSize.height, corners: [.topLeft, .bottomLeft])

                        place(1, x: leftWidth + spacing, width: rightWidth, height: secondHeight, corners: [.topRight])

                        place(2, x: leftWidth + spacing, y: secondHeight + spacing, width: rightWidth, height: thirdHeight, corners: [.bottomRight])
                    } else {
                        var width = maxSize.width
                        let firstHeight = floor(min(width / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66))
                        place(0, width: width, height: firstHeight, corners: .top)

                        width = (maxSize.width - spacing) / 2.0
                        let secondHeight = min(maxSize.height - firstHeight - spacing, round(min(width / photos[1].aspectRatio, width / photos[2].aspectRatio)))
                        place(1, y: firstHeight + spacing, width: width, height: secondHeight, corners: [.bottomLeft])

                        place(2, x: width + spacing, y: firstHeight + spacing, width: width, height: secondHeight, corners: [.bottomRight])
                    }

                } else if photos.count == 4 {
                    if firstRatio > 1.2 {
                        let w: CGFloat = maxSize.width
                        let h0: CGFloat = min(w / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66)
                        place(0, width: w, height: h0, corners: .top)

                        let available = w - 2 * spacing
                        let minimum = min(minWidth, available / 3)
                        let naturalHeight = available / (photos[1].aspectRatio + photos[2].aspectRatio + photos[3].aspectRatio)
                        let edge = max(minimum, available * 0.33)
                        let w0 = min(max(edge, naturalHeight * photos[1].aspectRatio), available - 2 * minimum)
                        let w2 = min(max(edge, naturalHeight * photos[3].aspectRatio), available - w0 - minimum)
                        let w1 = available - w0 - w2
                        let h = min(maxSize.height - h0 - spacing, naturalHeight)
                        place(1, y: h0 + spacing, width: w0, height: h, corners: [.bottomLeft])

                        place(2, x: w0 + spacing, y: h0 + spacing, width: w1, height: h, corners: [])

                        place(3, x: w0 + w1 + 2 * spacing, y: h0 + spacing, width: w2, height: h, corners: [.bottomRight])
                    } else {
                        let h: CGFloat = maxSize.height
                        let w0: CGFloat = min(h * photos[0].aspectRatio, (maxSize.width - spacing) * 0.6)
                        place(0, width: w0, height: h, corners: [.topLeft, .bottomLeft])

                        var w: CGFloat  = (maxSize.height - 2 * spacing) / (1.0 / photos[1].aspectRatio + 1.0 /  photos[2].aspectRatio + 1.0 / photos[3].aspectRatio)
                        let h0: CGFloat = w / photos[1].aspectRatio
                        let h1: CGFloat = w / photos[2].aspectRatio
                        let h2: CGFloat = w / photos[3].aspectRatio
                        w = min(maxSize.width - w0 - spacing, w)
                        place(1, x: w0 + spacing, width: w, height: h0, corners: [.topRight])

                        place(2, x: w0 + spacing, y: h0 + spacing, width: w, height: h1, corners: [])

                        place(3, x: w0 + spacing, y: h0 + h1 + 2 * spacing, width: w, height: h2, corners: [.bottomRight])
                    }
                }
            }

            if forceCalc || photos.count >= 5 {
                let croppedRatios = photos.map { photo in
                    let ratio = averageAspectRatio > 1.1 ? max(1, photo.aspectRatio) : min(1, photo.aspectRatio)
                    return max(0.66667, min(1.7, ratio))
                }
                let optimal = Self.bestLayout(ratios: croppedRatios, middleRowLimit: averageAspectRatio < 0.85 ? 4 : 3,
                                              maxSize: maxSize, spacing: spacing, minHeight: minWidth)

                var index: Int = 0
                var y: CGFloat = 0.0
                for (i, count) in optimal.lineCounts.enumerated() {
                    let lineHeight: CGFloat = optimal.heights[i]
                    var x: CGFloat = 0.0

                    for k in 0 ..< count {
                        var corners: Corners = []
                        if i == 0 {
                            if k == 0 { corners.insert(.topLeft) }
                            if k == count - 1 { corners.insert(.topRight) }
                        }
                        if i == optimal.lineCounts.count - 1 {
                            if k == 0 { corners.insert(.bottomLeft) }
                            if k == count - 1 { corners.insert(.bottomRight) }
                        }
                        let width: CGFloat = croppedRatios[index] * lineHeight
                        place(index, x: x, y: y, width: width, height: lineHeight, corners: corners)

                        x += width + spacing
                        index += 1
                    }

                    y += lineHeight + spacing
                }
            }
        }

        let naturalWidth = photos.map { $0.layoutFrame.origin.x + $0.layoutFrame.size.width }.max() ?? 0
        let width = photos.count > 1 ? max(naturalWidth, minimumWidth) : naturalWidth
        for index in photos.indices where width > naturalWidth {
            let frame = photos[index].layoutFrame, stretch = (width + spacing) / (naturalWidth + spacing)
            photos[index].layoutFrame.origin.x = frame.origin.x * stretch
            photos[index].layoutFrame.size.width = (frame.size.width + spacing) * stretch - spacing
        }
        let height = photos.map { $0.layoutFrame.origin.y + $0.layoutFrame.size.height }.max() ?? 0
        let density = scale.isFinite && scale > 0 ? scale : 1
        func pixel(_ value: CGFloat) -> CGFloat { floor(value * density) / density }
        size = CGSize(width: pixel(width), height: pixel(height))
        cells = photos.map { photo in
            var photo = photo
            let frame = photo.layoutFrame
            photo.layoutFrame = CGRect(origin: CGPoint(x: pixel(frame.origin.x), y: pixel(frame.origin.y)),
                                       size: CGSize(width: pixel(frame.size.width), height: pixel(frame.size.height)))
            return photo
        }
    }

    private static func bestLayout(ratios: [CGFloat], middleRowLimit: Int, maxSize: CGSize, spacing: CGFloat, minHeight: CGFloat) -> GroupedLayoutAttempt {
        let targetHeight = maxSize.height / 3 * 4
        var counts: [Int] = [], heights: [CGFloat] = []
        let firstHeight = (maxSize.width - CGFloat(ratios.count - 1) * spacing) / ratios.reduce(0, +)
        var best = GroupedLayoutAttempt(lineCounts: [ratios.count], heights: [firstHeight])
        var bestDifference = abs(firstHeight - targetHeight) * (firstHeight < minHeight ? 1.5 : 1)

        func enumerate(_ limits: [Int], row: Int, start: Int, decreases: Bool) {
            guard row < limits.count else {
                let totalHeight = heights.reduce(spacing * CGFloat(heights.count - 1), +)
                let difference = abs(totalHeight - targetHeight) * (decreases ? 1.5 : 1) * (heights.contains { $0 < minHeight } ? 1.5 : 1)
                if difference < bestDifference {
                    best = GroupedLayoutAttempt(lineCounts: counts, heights: heights)
                    bestDifference = difference
                }
                return
            }

            let remaining = ratios.count - start
            let rowsAfter = limits.count - row - 1
            let minimum = rowsAfter == 0 ? remaining : 1
            let maximum = min(limits[row], remaining - rowsAfter)
            guard minimum <= maximum else { return }
            var ratioSum: CGFloat = 0
            for count in 1...maximum {
                ratioSum += ratios[start + count - 1]
                guard count >= minimum else { continue }
                let decreases = decreases || (counts.last ?? count) > count
                counts.append(count)
                heights.append((maxSize.width - CGFloat(count - 1) * spacing) / ratioSum)
                enumerate(limits, row: row + 1, start: start + count, decreases: decreases)
                counts.removeLast()
                heights.removeLast()
            }
        }

        enumerate([3, 3], row: 0, start: 0, decreases: false)
        enumerate([3, middleRowLimit, 3], row: 0, start: 0, decreases: false)
        enumerate([3, 3, 3, 3], row: 0, start: 0, decreases: false)
        return best
    }
}
