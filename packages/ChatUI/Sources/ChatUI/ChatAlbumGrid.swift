import Cocoa
import TGUIKit

private struct GroupedLayoutAttempt {
    let lineCounts:[Int]
    let heights:[CGFloat]
    init(lineCounts:[Int], heights: [CGFloat]) {
        self.lineCounts = lineCounts
        self.heights = heights
    }
}

struct ChatAlbumGrid {
    struct Cell {
        let imageSize: CGSize
        let aspectRatio: CGFloat
        var layoutFrame: CGRect = .zero
        var positionFlags: LayoutPositionFlags = []

        init(size: CGSize, preview: Bool) {
            imageSize = size
            aspectRatio = preview ? 1 : size.width / size.height
        }
    }

    let cells: [Cell]
    let size: CGSize

    init(sizes: [CGSize], maxSize: CGSize, spacing: CGFloat, preview: Bool = false, scale: CGFloat) {
        var photos: [Cell] = []
        if sizes.isEmpty {
            cells = []
            size = .zero
            return
        }
        if sizes.count == 1 {
            let photo = Cell(size: sizes[0], preview: preview)
            photos.append(photo)
            photos[0].layoutFrame = NSMakeRect(0, 0, photos[0].imageSize.width, photos[0].imageSize.height)
            photos[0].positionFlags = .none
        } else {
            var proportions: String = ""
            var averageAspectRatio: CGFloat = 1.0
            var forceCalc: Bool = false
            for size in sizes {
                let photo = Cell(size: size, preview: preview)
                photos.append(photo)

                if photo.aspectRatio > 1.2 {
                    proportions += "w"
                } else if photo.aspectRatio < 0.8 {
                    proportions += "n"
                } else {
                    proportions += "q"
                }
                averageAspectRatio += photo.aspectRatio

                if photo.aspectRatio > 2.0 {
                    forceCalc = true
                }
            }

            let minWidth: CGFloat = 70
            let maxAspectRatio = maxSize.width / maxSize.height
            if (photos.count > 0) {
                averageAspectRatio = averageAspectRatio / CGFloat(photos.count)
            }

            if !forceCalc {
                if photos.count == 2 {
                    if proportions == "ww" && averageAspectRatio > 1.4 * maxAspectRatio && photos[1].aspectRatio - photos[0].aspectRatio < 0.2 {
                        let width: CGFloat = maxSize.width
                        let height:CGFloat = min(width / photos[0].aspectRatio, min(width / photos[1].aspectRatio, (maxSize.height - spacing) / 2.0))

                        photos[0].layoutFrame = NSMakeRect(0.0, 0.0, width, height)
                        photos[0].positionFlags = [.top, .left, .right]

                        photos[1].layoutFrame = NSMakeRect(0.0, height + spacing, width, height)
                        photos[1].positionFlags = [.bottom, .left, .right]
                    } else if proportions == "ww" || proportions == "qq" {
                        let width: CGFloat = (maxSize.width - spacing) / 2.0
                        let height: CGFloat = min(width / photos[0].aspectRatio, min(width / photos[1].aspectRatio, maxSize.height))

                        photos[0].layoutFrame = NSMakeRect(0.0, 0.0, width, height)
                        photos[0].positionFlags = [.top, .left, .bottom]

                        photos[1].layoutFrame = NSMakeRect(width + spacing, 0.0, width, height)
                        photos[1].positionFlags = [.top, .right, .bottom]
                    } else {
                        let firstWidth: CGFloat = (maxSize.width - spacing) / photos[1].aspectRatio / (1.0 / photos[0].aspectRatio + 1.0 / photos[1].aspectRatio)
                        let secondWidth: CGFloat = maxSize.width - firstWidth - spacing
                        let height: CGFloat = min(maxSize.height, min(firstWidth / photos[0].aspectRatio, secondWidth / photos[1].aspectRatio))

                        photos[0].layoutFrame = NSMakeRect(0.0, 0.0, firstWidth, height)
                        photos[0].positionFlags = [.top, .left, .bottom]

                        photos[1].layoutFrame = NSMakeRect(firstWidth + spacing, 0.0, secondWidth, height)
                        photos[1].positionFlags = [.top, .right, .bottom]
                    }
                } else if photos.count == 3 {
                    if proportions.hasPrefix("n") {
                        let firstHeight = maxSize.height

                        let thirdHeight = min((maxSize.height - spacing) * 0.5, round(photos[1].aspectRatio * (maxSize.width - spacing) / (photos[2].aspectRatio + photos[1].aspectRatio)))
                        let secondHeight = maxSize.height - thirdHeight - spacing
                        let rightWidth = max(minWidth, min((maxSize.width - spacing) * 0.5, round(min(thirdHeight * photos[2].aspectRatio, secondHeight * photos[1].aspectRatio))))

                        let leftWidth = round(min(firstHeight * photos[0].aspectRatio, (maxSize.width - spacing - rightWidth)))
                        photos[0].layoutFrame = CGRect(x: 0.0, y: 0.0, width: leftWidth, height: firstHeight)
                        photos[0].positionFlags = [.top, .left, .bottom]

                        photos[1].layoutFrame = CGRect(x: leftWidth + spacing, y: 0.0, width: rightWidth, height: secondHeight)
                        photos[1].positionFlags = [.right, .top]

                        photos[2].layoutFrame = CGRect(x: leftWidth + spacing, y: secondHeight + spacing, width: rightWidth, height: thirdHeight)
                        photos[2].positionFlags = [.right, .bottom]
                    } else {
                        var width = maxSize.width
                        let firstHeight = floor(min(width / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66))
                        photos[0].layoutFrame = CGRect(x: 0.0, y: 0.0, width: width, height: firstHeight)
                        photos[0].positionFlags = [.top, .left, .right]

                        width = (maxSize.width - spacing) / 2.0
                        let secondHeight = min(maxSize.height - firstHeight - spacing, round(min(width / photos[1].aspectRatio, width / photos[2].aspectRatio)))
                        photos[1].layoutFrame = CGRect(x: 0.0, y: firstHeight + spacing, width: width, height: secondHeight)
                        photos[1].positionFlags = [.left, .bottom]

                        photos[2].layoutFrame = CGRect(x: width + spacing, y: firstHeight + spacing, width: width, height: secondHeight)
                        photos[2].positionFlags = [.right, .bottom]
                    }

                } else if photos.count == 4 {
                    if proportions == "www" || proportions.hasPrefix("w") {
                        let w: CGFloat = maxSize.width
                        let h0: CGFloat = min(w / photos[0].aspectRatio, (maxSize.height - spacing) * 0.66)
                        photos[0].layoutFrame = NSMakeRect(0.0, 0.0, w, h0)
                        photos[0].positionFlags = [.top, .left, .right]

                        var h: CGFloat = (maxSize.width - 2 * spacing) / (photos[1].aspectRatio + photos[2].aspectRatio + photos[3].aspectRatio)
                        let w0: CGFloat = max((maxSize.width - 2 * spacing) * 0.33, h * photos[1].aspectRatio)
                        var w2: CGFloat = max((maxSize.width - 2 * spacing) * 0.33, h * photos[3].aspectRatio)
                        var w1: CGFloat = w - w0 - w2 - 2 * spacing

                        if w1 < minWidth {
                            w2 -= minWidth - w1
                            w1 = minWidth
                        }

                        h = min(maxSize.height - h0 - spacing, h)
                        photos[1].layoutFrame = NSMakeRect(0.0, h0 + spacing, w0, h)
                        photos[1].positionFlags = [.left, .bottom]

                        photos[2].layoutFrame = NSMakeRect(w0 + spacing, h0 + spacing, w1, h)
                        photos[2].positionFlags = [.bottom]

                        photos[3].layoutFrame = NSMakeRect(w0 + w1 + 2 * spacing, h0 + spacing, w2, h)
                        photos[3].positionFlags = [.right, .bottom]
                    } else {
                        let h: CGFloat = maxSize.height
                        let w0: CGFloat = min(h * photos[0].aspectRatio, (maxSize.width - spacing) * 0.6)
                        photos[0].layoutFrame = NSMakeRect(0.0, 0.0, w0, h)
                        photos[0].positionFlags = [.top, .left, .bottom]

                        var w: CGFloat  = (maxSize.height - 2 * spacing) / (1.0 / photos[1].aspectRatio + 1.0 /  photos[2].aspectRatio + 1.0 / photos[3].aspectRatio)
                        let h0: CGFloat = w / photos[1].aspectRatio
                        let h1: CGFloat = w / photos[2].aspectRatio
                        let h2: CGFloat = w / photos[3].aspectRatio
                        w = min(maxSize.width - w0 - spacing, w)
                        photos[1].layoutFrame = NSMakeRect(w0 + spacing, 0.0, w, h0)
                        photos[1].positionFlags = [.right, .top]

                        photos[2].layoutFrame = NSMakeRect(w0 + spacing, h0 + spacing, w, h1)
                        photos[2].positionFlags = [.right]

                        photos[3].layoutFrame = NSMakeRect(w0 + spacing, h0 + h1 + 2 * spacing, w, h2)
                        photos[3].positionFlags = [.right, .bottom]
                    }
                }
            }

            if forceCalc || photos.count >= 5 {
                var croppedRatios:[CGFloat] = []
                for photo in photos {
                    let aspectRatio = photo.aspectRatio
                    var croppedRatio = aspectRatio
                    if averageAspectRatio > 1.1 {
                        croppedRatio = max(1.0, aspectRatio)
                    } else {
                        croppedRatio = min(1.0, aspectRatio)
                    }
                    croppedRatio = max(0.66667, min(1.7, croppedRatio))
                    croppedRatios.append(croppedRatio)
                }

                func multiHeight(_ ratios: [CGFloat]) -> CGFloat {
                    var ratioSum: CGFloat = 0
                    for ratio in ratios {
                        ratioSum += ratio
                    }
                    return (maxSize.width - (CGFloat(ratios.count) - 1) * spacing) / ratioSum
                }

                var attempts: [GroupedLayoutAttempt] = []

                func addAttempt(_ lineCounts:[Int], _ heights:[CGFloat])  {
                    attempts.append(GroupedLayoutAttempt(lineCounts: lineCounts, heights: heights))
                }


                addAttempt([croppedRatios.count], [multiHeight(croppedRatios)])


                var secondLine:Int = 0
                var thirdLine:Int = 0
                var fourthLine:Int = 0

                for firstLine in 1 ..< croppedRatios.count {
                    secondLine = croppedRatios.count - firstLine
                    if firstLine > 3 || secondLine > 3 {
                        continue
                    }

                    addAttempt([firstLine, croppedRatios.count - firstLine], [multiHeight(croppedRatios.subarray(with: NSMakeRange(0, firstLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine, croppedRatios.count - firstLine)))])
                }

                for firstLine in 1 ..< croppedRatios.count - 1 {
                    for secondLine in 1..<croppedRatios.count - firstLine {
                        thirdLine = croppedRatios.count - firstLine - secondLine
                        if firstLine > 3 || secondLine > (averageAspectRatio < 0.85 ? 4 : 3) || thirdLine > 3 {
                            continue
                        }
                        addAttempt([firstLine, secondLine, thirdLine], [multiHeight(croppedRatios.subarray(with: NSMakeRange(0, firstLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine, croppedRatios.count - firstLine - thirdLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine + secondLine, croppedRatios.count - firstLine - secondLine)))])

                    }
                }
                if croppedRatios.count > 2 {
                    for firstLine in 1 ..< croppedRatios.count - 2 {
                        for secondLine in 1 ..< croppedRatios.count - firstLine {
                            for thirdLine in 1 ..< croppedRatios.count - firstLine - secondLine {
                                fourthLine = croppedRatios.count - firstLine - secondLine - thirdLine
                                if firstLine > 3 || secondLine > 3 || thirdLine > 3 || fourthLine > 3 {
                                    continue
                                }

                                addAttempt([firstLine, secondLine, thirdLine, fourthLine], [multiHeight(croppedRatios.subarray(with: NSMakeRange(0, firstLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine, croppedRatios.count - firstLine - thirdLine - fourthLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine + secondLine, croppedRatios.count - firstLine - secondLine - fourthLine))), multiHeight(croppedRatios.subarray(with: NSMakeRange(firstLine + secondLine + thirdLine, croppedRatios.count - firstLine - secondLine - thirdLine)))])
                            }
                        }
                    }
                }


                let maxHeight: CGFloat = maxSize.height / 3 * 4
                var optimal: GroupedLayoutAttempt? = nil
                var optimalDiff: CGFloat = 0.0
                for attempt in attempts {
                    var totalHeight: CGFloat = spacing * (CGFloat(attempt.heights.count) - 1)
                    var minLineHeight: CGFloat = .greatestFiniteMagnitude
                    var maxLineHeight: CGFloat = 0.0
                    for lineHeight in attempt.heights {
                        totalHeight += lineHeight
                        if lineHeight < minLineHeight {
                            minLineHeight = lineHeight
                        }
                        if lineHeight > maxLineHeight {
                            maxLineHeight = lineHeight
                        }
                    }

                    var diff: CGFloat = abs(totalHeight - maxHeight)

                    if (attempt.lineCounts.count > 1) {
                        if (attempt.lineCounts[0] > attempt.lineCounts[1])
                            || (attempt.lineCounts.count > 2 && attempt.lineCounts[1] > attempt.lineCounts[2])
                            || (attempt.lineCounts.count > 3 && attempt.lineCounts[2] > attempt.lineCounts[3]) {
                            diff *= 1.5
                        }
                    }

                    if minLineHeight < minWidth {
                        diff *= 1.5
                    }

                    if (optimal == nil || diff < optimalDiff)
                    {
                        optimal = attempt
                        optimalDiff = diff
                    }
                }

                var index: Int = 0
                var y: CGFloat = 0.0
                if let optimal = optimal {
                    for i in 0 ..< optimal.lineCounts.count {
                        let count: Int = optimal.lineCounts[i]
                        let lineHeight: CGFloat = optimal.heights[i]
                        var x: CGFloat = 0.0

                        var positionFlags: LayoutPositionFlags  = [.none]
                        if i == 0 {
                            positionFlags.insert(.top)
                        }
                        if i == optimal.lineCounts.count - 1 {
                            positionFlags.insert(.bottom)
                        }

                        for k in 0 ..< count
                        {
                            var innerPositionFlags:LayoutPositionFlags = positionFlags

                            if k == 0 {
                                innerPositionFlags.insert(.left)
                            }
                            if k == count - 1 {
                                innerPositionFlags.insert(.right)
                            }

                            if positionFlags == .none {
                                innerPositionFlags.insert(.inside)
                            }

                            let ratio: CGFloat = croppedRatios[index]
                            let width: CGFloat = ratio * lineHeight
                            photos[index].layoutFrame = NSMakeRect(x, y, width, lineHeight)
                            photos[index].positionFlags = innerPositionFlags

                            x += width + spacing
                            index += 1
                        }

                        y += lineHeight + spacing
                    }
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
}
