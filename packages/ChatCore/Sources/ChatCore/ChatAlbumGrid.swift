import QuartzCore
import LoomAppKit

private struct GroupedLayoutAttempt {
    let lineCounts:[Int]
    let heights:[CGFloat]
}

public struct ChatAlbumGrid {
    public struct Cell {
        public let aspectRatio: CGFloat
        public var layoutFrame: CGRect = .zero
        public var positionFlags: CACornerMask = []

        public init(size: CGSize, preview: Bool) {
            aspectRatio = preview ? 1 : size.width / size.height
        }
    }

    private static func isSquare(_ ratio: CGFloat) -> Bool {
        !(ratio > 1.2 || ratio < 0.8)
    }

    public let cells: [Cell]
    public let size: CGSize

    public init(sizes: [CGSize], maxSize: CGSize, spacing: CGFloat, preview: Bool = false, scale: CGFloat) {
        if sizes.isEmpty {
            cells = []
            size = .zero
            return
        }
        var photos = sizes.map { Cell(size: $0, preview: preview) }
        func place(_ index: Int, x: CGFloat = 0, y: CGFloat = 0, width: CGFloat, height: CGFloat, corners: CACornerMask) {
            photos[index].layoutFrame = CGRect(x: x, y: y, width: width, height: height)
            photos[index].positionFlags = corners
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

                        place(0, width: width, height: height, corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])

                        place(1, y: height + spacing, width: width, height: height, corners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
                    } else if bothWide || bothSquare {
                        let width = (maxSize.width - spacing) / 2
                        let height = min(width / firstRatio, min(width / secondRatio, maxSize.height))
                        place(0, width: width, height: height, corners: [.layerMinXMinYCorner, .layerMinXMaxYCorner])
                        place(1, x: width + spacing, width: width, height: height, corners: [.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
                    } else {
                        let firstWidth = (maxSize.width - spacing) / secondRatio / (1 / firstRatio + 1 / secondRatio)
                        let secondWidth = maxSize.width - firstWidth - spacing
                        let height = min(maxSize.height, min(firstWidth / firstRatio, secondWidth / secondRatio))
                        place(0, width: firstWidth, height: height, corners: [.layerMinXMinYCorner, .layerMinXMaxYCorner])
                        place(1, x: firstWidth + spacing, width: secondWidth, height: height, corners: [.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
                    }
                } else if photos.count == 3 {
                    if firstRatio < 0.8 {
                        let firstHeight = maxSize.height

                        let thirdHeight = min((maxSize.height - spacing) * 0.5, round(photos[1].aspectRatio * (maxSize.width - spacing) / (photos[2].aspectRatio + photos[1].aspectRatio)))
                        let secondHeight = maxSize.height - thirdHeight - spacing
                        let rightWidth = max(minWidth, min((maxSize.width - spacing) * 0.5, round(min(thirdHeight * photos[2].aspectRatio, secondHeight * photos[1].aspectRatio))))

                        let leftWidth = round(min(firstHeight * photos[0].aspectRatio, (maxSize.width - spacing - rightWidth)))
                        place(0, width: leftWidth, height: firstHeight, corners: [.layerMinXMinYCorner, .layerMinXMaxYCorner])

                        place(1, x: leftWidth + spacing, width: rightWidth, height: secondHeight, corners: [.layerMaxXMinYCorner])

                        place(2, x: leftWidth + spacing, y: secondHeight + spacing, width: rightWidth, height: thirdHeight, corners: [.layerMaxXMaxYCorner])
                    } else {
                        var width = maxSize.width
                        let firstHeight = floor(min(width / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66))
                        place(0, width: width, height: firstHeight, corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])

                        width = (maxSize.width - spacing) / 2.0
                        let secondHeight = min(maxSize.height - firstHeight - spacing, round(min(width / photos[1].aspectRatio, width / photos[2].aspectRatio)))
                        place(1, y: firstHeight + spacing, width: width, height: secondHeight, corners: [.layerMinXMaxYCorner])

                        place(2, x: width + spacing, y: firstHeight + spacing, width: width, height: secondHeight, corners: [.layerMaxXMaxYCorner])
                    }

                } else if photos.count == 4 {
                    if firstRatio > 1.2 {
                        let w: CGFloat = maxSize.width
                        let h0: CGFloat = min(w / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66)
                        place(0, width: w, height: h0, corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])

                        var h: CGFloat = (maxSize.width - 2 * spacing) / (photos[1].aspectRatio + photos[2].aspectRatio + photos[3].aspectRatio)
                        let w0: CGFloat = max((maxSize.width - 2 * spacing) * 0.33, h * photos[1].aspectRatio)
                        var w2: CGFloat = max((maxSize.width - 2 * spacing) * 0.33, h * photos[3].aspectRatio)
                        var w1: CGFloat = w - w0 - w2 - 2 * spacing

                        if w1 < minWidth {
                            w2 -= minWidth - w1
                            w1 = minWidth
                        }

                        h = min(maxSize.height - h0 - spacing, h)
                        place(1, y: h0 + spacing, width: w0, height: h, corners: [.layerMinXMaxYCorner])

                        place(2, x: w0 + spacing, y: h0 + spacing, width: w1, height: h, corners: [])

                        place(3, x: w0 + w1 + 2 * spacing, y: h0 + spacing, width: w2, height: h, corners: [.layerMaxXMaxYCorner])
                    } else {
                        let h: CGFloat = maxSize.height
                        let w0: CGFloat = min(h * photos[0].aspectRatio, (maxSize.width - spacing) * 0.6)
                        place(0, width: w0, height: h, corners: [.layerMinXMinYCorner, .layerMinXMaxYCorner])

                        var w: CGFloat  = (maxSize.height - 2 * spacing) / (1.0 / photos[1].aspectRatio + 1.0 /  photos[2].aspectRatio + 1.0 / photos[3].aspectRatio)
                        let h0: CGFloat = w / photos[1].aspectRatio
                        let h1: CGFloat = w / photos[2].aspectRatio
                        let h2: CGFloat = w / photos[3].aspectRatio
                        w = min(maxSize.width - w0 - spacing, w)
                        place(1, x: w0 + spacing, width: w, height: h0, corners: [.layerMaxXMinYCorner])

                        place(2, x: w0 + spacing, y: h0 + spacing, width: w, height: h1, corners: [])

                        place(3, x: w0 + spacing, y: h0 + h1 + 2 * spacing, width: w, height: h2, corners: [.layerMaxXMaxYCorner])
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
                for i in 0 ..< optimal.lineCounts.count {
                    let count: Int = optimal.lineCounts[i]
                    let lineHeight: CGFloat = optimal.heights[i]
                    var x: CGFloat = 0.0

                    for k in 0 ..< count {
                        var corners: CACornerMask = []
                        if i == 0 {
                            if k == 0 { corners.insert(.layerMinXMinYCorner) }
                            if k == count - 1 { corners.insert(.layerMaxXMinYCorner) }
                        }
                        if i == optimal.lineCounts.count - 1 {
                            if k == 0 { corners.insert(.layerMinXMaxYCorner) }
                            if k == count - 1 { corners.insert(.layerMaxXMaxYCorner) }
                        }
                        let ratio: CGFloat = croppedRatios[index]
                        let width: CGFloat = ratio * lineHeight
                        place(index, x: x, y: y, width: width, height: lineHeight, corners: corners)

                        x += width + spacing
                        index += 1
                    }

                    y += lineHeight + spacing
                }
            }
        }

        let width = photos.map { $0.layoutFrame.maxX }.max() ?? 0
        let height = photos.map { $0.layoutFrame.maxY }.max() ?? 0
        size = CGSize(width: floorToScreenPixels(scale, width), height: floorToScreenPixels(scale, height))
        cells = photos.map { photo in
            var photo = photo
            let frame = photo.layoutFrame
            photo.layoutFrame = CGRect(x: floorToScreenPixels(scale, frame.minX), y: floorToScreenPixels(scale, frame.minY),
                                       width: floorToScreenPixels(scale, frame.width), height: floorToScreenPixels(scale, frame.height))
            return photo
        }
    }

    private static func bestLayout(ratios: [CGFloat], middleRowLimit: Int, maxSize: CGSize, spacing: CGFloat, minHeight: CGFloat) -> GroupedLayoutAttempt {
        let targetHeight = maxSize.height / 3 * 4
        var counts: [Int] = []
        var heights: [CGFloat] = []
        counts.reserveCapacity(4)
        heights.reserveCapacity(4)
        let firstHeight = (maxSize.width - CGFloat(ratios.count - 1) * spacing) / ratios.reduce(0, +)
        var best = GroupedLayoutAttempt(lineCounts: [ratios.count], heights: [firstHeight])
        var bestDifference = abs(firstHeight - targetHeight)
        if firstHeight < minHeight {
            bestDifference *= 1.5
        }

        func enumerate(_ limits: [Int], row: Int, start: Int, decreases: Bool) {
            guard row < limits.count else {
                var totalHeight = spacing * CGFloat(heights.count - 1)
                for height in heights {
                    totalHeight += height
                }
                var difference = abs(totalHeight - targetHeight)
                if decreases {
                    difference *= 1.5
                }
                if heights.contains(where: { $0 < minHeight }) {
                    difference *= 1.5
                }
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
