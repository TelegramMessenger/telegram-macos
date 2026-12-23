import Foundation

public struct CanvasPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum CanvasStrokeGeometry {
    public static func densePoints(_ points: [CanvasPoint]) -> [CanvasPoint] {
        guard points.count > 2 else {
            return points
        }
        var result: [CanvasPoint] = [points[0]]
        var current = points[0]
        for i in 1 ..< points.count - 1 {
            let control = points[i]
            let end = CanvasPoint(
                x: (points[i].x + points[i + 1].x) / 2.0,
                y: (points[i].y + points[i + 1].y) / 2.0
            )
            let length = hypot(control.x - current.x, control.y - current.y) + hypot(end.x - control.x, end.y - control.y)
            let steps = length.isFinite ? max(2, min(48, Int(min(length / 2.0, 48.0)))) : 2
            for step in 1 ... steps {
                let t = Double(step) / Double(steps)
                let oneMinusT = 1 - t
                let x = oneMinusT * oneMinusT * current.x + 2 * oneMinusT * t * control.x + t * t * end.x
                let y = oneMinusT * oneMinusT * current.y + 2 * oneMinusT * t * control.y + t * t * end.y
                result.append(CanvasPoint(x: x, y: y))
            }
            current = end
        }
        result.append(points[points.count - 1])
        return result
    }

    public static func arrowHead(
        points: [CanvasPoint],
        lineWidth: Double,
        width: Double,
        height: Double
    ) -> (start: CanvasPoint, tip: CanvasPoint, end: CanvasPoint)? {
        let dense = densePoints(points)
        guard dense.count > 4, let last = dense.last else {
            return nil
        }
        let longSide = max(width, height)
        let arrowLength = max(max(10.0, longSide * 0.02), lineWidth * 3.0)
        var origin: CanvasPoint?
        for point in dense.reversed().prefix(200) {
            if hypot(point.x - last.x, point.y - last.y) > arrowLength * 0.5 {
                origin = point
                break
            }
        }
        guard let origin else {
            return nil
        }
        let angle = atan2(last.y - origin.y, last.x - origin.x) + .pi
        let start = CanvasPoint(
            x: last.x + arrowLength * cos(angle - 0.45),
            y: last.y + arrowLength * sin(angle - 0.45)
        )
        let end = CanvasPoint(
            x: last.x + arrowLength * cos(angle + 0.45),
            y: last.y + arrowLength * sin(angle + 0.45)
        )
        return (start: start, tip: last, end: end)
    }

    public static func markerStamps(
        points: [CanvasPoint],
        lineWidth: Double,
        alpha: Double
    ) -> (step: Double, stampAlpha: Double, positions: [CanvasPoint]) {
        let step = max(1.0, lineWidth / 16.0)
        let stampAlpha = min(1.0, alpha / max(1.0, lineWidth / step) * 5.5)
        var positions: [CanvasPoint] = []
        var last: CanvasPoint?
        for sample in densePoints(points) {
            if let last, hypot(sample.x - last.x, sample.y - last.y) < step {
                continue
            }
            last = sample
            positions.append(sample)
        }
        return (step: step, stampAlpha: stampAlpha, positions: positions)
    }

    public static func neonParameters(
        width: Double,
        height: Double,
        lightness: Double
    ) -> (strokeWidth: Double, shadowRadius: Double, shift: Double, usesDarkFallback: Bool) {
        let minDimension = min(width, height)
        let strokeWidth = minDimension * 0.008
        let shadowRadius = minDimension * 0.02
        let shift = max(width, height) * 2.0 + 1000.0
        return (strokeWidth: strokeWidth, shadowRadius: shadowRadius, shift: shift, usesDarkFallback: lightness < 0.01)
    }
}

public struct CanvasVectorPlan: Equatable, Sendable {
    public let lineStart: CanvasPoint
    public let startControl: CanvasPoint
    public let incoming: CanvasPoint
    public let midPoint: CanvasPoint
    public let outgoing: CanvasPoint
    public let endControl: CanvasPoint
    public let lineEnd: CanvasPoint
    public let endArrow: (CanvasPoint, CanvasPoint, CanvasPoint)?
    public let startArrow: (CanvasPoint, CanvasPoint, CanvasPoint)?

    public static func == (lhs: CanvasVectorPlan, rhs: CanvasVectorPlan) -> Bool {
        func sameTriangle(
            _ a: (CanvasPoint, CanvasPoint, CanvasPoint)?,
            _ b: (CanvasPoint, CanvasPoint, CanvasPoint)?
        ) -> Bool {
            switch (a, b) {
            case (nil, nil):
                return true
            case let (left?, right?):
                return left.0 == right.0 && left.1 == right.1 && left.2 == right.2
            default:
                return false
            }
        }
        return lhs.lineStart == rhs.lineStart
            && lhs.startControl == rhs.startControl
            && lhs.incoming == rhs.incoming
            && lhs.midPoint == rhs.midPoint
            && lhs.outgoing == rhs.outgoing
            && lhs.endControl == rhs.endControl
            && lhs.lineEnd == rhs.lineEnd
            && sameTriangle(lhs.endArrow, rhs.endArrow)
            && sameTriangle(lhs.startArrow, rhs.startArrow)
    }
}

extension CanvasVectorGeometry {
    private static func pointAt(_ point: CanvasPoint, distance: Double, angle: Double) -> CanvasPoint {
        CanvasPoint(x: distance * cos(angle) + point.x, y: distance * sin(angle) + point.y)
    }

    private static func angleBetween(_ from: CanvasPoint, _ to: CanvasPoint) -> Double {
        atan2(to.y - from.y, to.x - from.x)
    }

    private static func arrowTriangle(
        from point: CanvasPoint,
        controlPoint: CanvasPoint,
        width: Double,
        height: Double
    ) -> (CanvasPoint, CanvasPoint, CanvasPoint) {
        let angle = atan2(point.y - controlPoint.y, point.x - controlPoint.x)
        let angleAdjustment = atan2(width, -height)
        let distance = hypot(width, height)
        return (
            point,
            pointAt(point, distance: distance, angle: angle - angleAdjustment),
            pointAt(point, distance: distance, angle: angle + angleAdjustment)
        )
    }

    public static func curvePlan(
        start: CanvasPoint,
        end: CanvasPoint,
        mid: CanvasPoint,
        lineWidth: Double,
        hasArrow: Bool,
        twoSided: Bool
    ) -> CanvasVectorPlan {
        let midCoordinates = midPoint(start: (start.x, start.y), end: (end.x, end.y), mid: (mid.x, mid.y))
        let resolvedMid = CanvasPoint(x: midCoordinates.x, y: midCoordinates.y)
        let halfStartPlusMid = CanvasPoint(
            x: (start.x + 2 * resolvedMid.x) / 2,
            y: (start.y + 2 * resolvedMid.y) / 2
        )
        let outgoing = CanvasPoint(
            x: (8 * resolvedMid.x + end.x - 2 * halfStartPlusMid.x) / 6,
            y: (8 * resolvedMid.y + end.y - 2 * halfStartPlusMid.y) / 6
        )
        let incoming = CanvasPoint(
            x: 2 * resolvedMid.x - outgoing.x,
            y: 2 * resolvedMid.y - outgoing.y
        )
        let startControl = CanvasPoint(
            x: halfStartPlusMid.x - 0.5 * outgoing.x,
            y: halfStartPlusMid.y - 0.5 * outgoing.y
        )
        let endControl = CanvasPoint(
            x: 0.5 * (end.x + outgoing.x),
            y: 0.5 * (end.y + outgoing.y)
        )
        let arrowWidth = lineWidth * 1.5
        let arrowHeight = lineWidth * 3.0
        var lineStart = start
        var lineEnd = end
        let endArrow: (CanvasPoint, CanvasPoint, CanvasPoint)?
        let startArrow: (CanvasPoint, CanvasPoint, CanvasPoint)?
        if hasArrow {
            lineEnd = pointAt(end, distance: -arrowHeight * 0.5, angle: angleBetween(outgoing, end))
            endArrow = arrowTriangle(from: end, controlPoint: outgoing, width: arrowWidth, height: arrowHeight)
            if twoSided {
                lineStart = pointAt(start, distance: -arrowHeight * 0.5, angle: angleBetween(startControl, start))
                startArrow = arrowTriangle(from: start, controlPoint: startControl, width: arrowWidth, height: arrowHeight)
            } else {
                startArrow = nil
            }
        } else {
            endArrow = nil
            startArrow = nil
        }
        return CanvasVectorPlan(
            lineStart: lineStart,
            startControl: startControl,
            incoming: incoming,
            midPoint: resolvedMid,
            outgoing: outgoing,
            endControl: endControl,
            lineEnd: lineEnd,
            endArrow: endArrow,
            startArrow: startArrow
        )
    }
}

extension GaussianBlur {
    public static func unpackFloatRGBA(_ bytes: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> [Float]? {
        guard width > 0, height > 0 else { return nil }
        let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: 16)
        let (paddingBytes, padOverflow) = bytesPerRow.multipliedReportingOverflow(by: height - 1)
        let (requiredBytes, requiredOverflow) = paddingBytes.addingReportingOverflow(rowBytes)
        let (area, areaOverflow) = width.multipliedReportingOverflow(by: height)
        let (pixelCount, countOverflow) = area.multipliedReportingOverflow(by: 4)
        guard !rowOverflow, !padOverflow, !requiredOverflow, !areaOverflow, !countOverflow,
              bytesPerRow >= rowBytes, bytes.count >= requiredBytes else {
            return nil
        }
        let floatsPerRow = width * 4
        var pixels = [Float](repeating: 0, count: pixelCount)
        for y in 0 ..< height {
            for x in 0 ..< floatsPerRow {
                let offset = y * bytesPerRow + x * 4
                let bits = UInt32(bytes[offset])
                    | UInt32(bytes[offset + 1]) << 8
                    | UInt32(bytes[offset + 2]) << 16
                    | UInt32(bytes[offset + 3]) << 24
                pixels[y * floatsPerRow + x] = Float(bitPattern: bits)
            }
        }
        return pixels
    }

    public static func packFloatRGBA(_ pixels: [Float]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: pixels.count * 4)
        for (index, value) in pixels.enumerated() {
            let bits = value.bitPattern
            output[index * 4] = UInt8(truncatingIfNeeded: bits)
            output[index * 4 + 1] = UInt8(truncatingIfNeeded: bits >> 8)
            output[index * 4 + 2] = UInt8(truncatingIfNeeded: bits >> 16)
            output[index * 4 + 3] = UInt8(truncatingIfNeeded: bits >> 24)
        }
        return output
    }
}
