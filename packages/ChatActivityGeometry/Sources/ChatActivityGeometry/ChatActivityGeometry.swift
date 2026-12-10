import Foundation
import CoreGraphics

fileprivate let minDiameter: CGFloat = 3.5

fileprivate let maxDiameter: CGFloat = 8.0

public func interpolate(from: CGFloat, to: CGFloat, value: CGFloat) -> CGFloat {
    return (1.0 - value) * from + value * to
}

public func radiusFunction(_ value: CGFloat, timeOffset: CGFloat) -> CGFloat {
    var clampedValue: CGFloat = value + timeOffset
    if clampedValue > 1.0 {
        clampedValue = clampedValue - floor(clampedValue)
    }
    if clampedValue < 0.4 {
        return interpolate(from: minDiameter, to: maxDiameter, value: clampedValue / 0.4)
    }
    else if clampedValue < 0.8 {
        return interpolate(from: maxDiameter, to: minDiameter, value: (clampedValue - 0.4) / 0.4)
    }
    else {
        return minDiameter
    }
}

public struct ActivityDotFrame {
    public let rect: CGRect
    public let alpha: CGFloat
}

public func typingDotsFrame(_ animationValue: CGFloat) -> [ActivityDotFrame] {
    let leftPadding: CGFloat = 5.0
    let topPadding: CGFloat = 7
    let distance: CGFloat = 12.0 / 2.0
    let minAlpha: CGFloat = 0.75
    let deltaAlpha: CGFloat = 1.0 - minAlpha
    var dots: [ActivityDotFrame] = []
    for (index, timeOffset) in [CGFloat(0.4), 0.2, 0.0].enumerated() {
        var radius = radiusFunction(animationValue, timeOffset: timeOffset)
        radius = (max(minDiameter, radius) - minDiameter) / (maxDiameter - minDiameter)
        radius = radius * 1.5
        let rect = NSMakeRect(leftPadding + distance * CGFloat(index) - minDiameter / 2.0 - radius / 2.0, topPadding - minDiameter / 2.0 - radius / 2.0, minDiameter + radius, minDiameter + radius)
        dots.append(ActivityDotFrame(rect: rect, alpha: radius * deltaAlpha + minAlpha))
    }
    return dots
}

public struct ActivityArcFrame {
    public let radius: CGFloat
    public let alpha: CGFloat
}

public let recordingActivityArcCenter = NSMakePoint(4, 7)

public let recordingActivityArcAngle = CGFloat(18.0 * .pi / 180.0)

public func recordingArcsFrame(_ animationValue: CGFloat) -> [ActivityArcFrame] {
    let delta: CGFloat = 5.0
    let value: CGFloat = animationValue * delta
    var arcs: [ActivityArcFrame] = []
    var radius = value
    var alpha = radius / (3 * delta)
    alpha = 1.0 - pow(cos(alpha * (CGFloat.pi / 2)), 50)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    radius = value + delta
    alpha = radius / (3.0 * delta)
    alpha = 1.0 - pow(cos(alpha * CGFloat.pi), 10)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    radius = value + delta * 2
    alpha = radius / (3.0 * delta)
    alpha = 1.0 - pow(cos(alpha * CGFloat.pi), 10)
    arcs.append(ActivityArcFrame(radius: radius, alpha: alpha))
    return arcs
}

public struct ChoosingStickerFrame {
    public let leftEye: CGRect
    public let rightEye: CGRect
    public let leftPupil: CGRect
    public let rightPupil: CGRect
}

public let choosingStickerActivitySize = NSMakeSize(24, 20)

public func choosingStickerFrame(_ animationValue: CGFloat) -> ChoosingStickerFrame {
    let size = choosingStickerActivitySize
    var heightProgress: CGFloat = animationValue * 4.0
    if heightProgress > 3.0 {
        heightProgress = 4.0 - heightProgress
    } else if heightProgress > 2.0 {
        heightProgress = heightProgress - 2.0
        heightProgress *= heightProgress
    } else if heightProgress > 1.0 {
        heightProgress = 2.0 - heightProgress
    } else {
        heightProgress *= heightProgress
    }

    var pupilProgress: CGFloat = animationValue * 4.0
    if pupilProgress > 2.0 {
        pupilProgress = 3.0 - pupilProgress
    }
    pupilProgress = min(1.0, max(0.0, pupilProgress))
    pupilProgress *= pupilProgress

    var positionProgress: CGFloat = animationValue * 2.0
    if positionProgress > 1.0 {
        positionProgress = 2.0 - positionProgress
    }

    let eyeWidth: CGFloat = 6.0
    let eyeHeight: CGFloat = 11.0 - 2.0 * heightProgress

    let eyeOffset: CGFloat = -1.0 + positionProgress * 2.0
    let leftCenter = CGPoint(x: size.width / 2.0 - eyeWidth - 1.0 + eyeOffset, y: size.height / 2.0)
    let rightCenter = CGPoint(x: size.width / 2.0 + 1.0 + eyeOffset, y: size.height / 2.0)

    let pupilSize: CGFloat = 4.0
    let pupilCenter = CGPoint(x: -1.0 + pupilProgress * 2.0, y: 0.0)

    return ChoosingStickerFrame(
        leftEye: CGRect(x: leftCenter.x - eyeWidth / 2.0, y: leftCenter.y - eyeHeight / 2.0, width: eyeWidth, height: eyeHeight),
        rightEye: CGRect(x: rightCenter.x - eyeWidth / 2.0, y: rightCenter.y - eyeHeight / 2.0, width: eyeWidth, height: eyeHeight),
        leftPupil: CGRect(x: leftCenter.x - pupilSize / 2.0 + pupilCenter.x * eyeWidth / 4.0, y: leftCenter.y - pupilSize / 2.0, width: pupilSize, height: pupilSize),
        rightPupil: CGRect(x: rightCenter.x - pupilSize / 2.0 + pupilCenter.x * eyeWidth / 4.0, y: rightCenter.y - pupilSize / 2.0, width: pupilSize, height: pupilSize)
    )
}

public let uploadingActivityTrack = CGRect(x: 7.0, y: 4.0, width: 26.0 / 2.0, height: 10.0 / 2.0)

public func uploadingBarFrame(_ animationValue: CGFloat) -> CGRect {
    let track = uploadingActivityTrack
    let progress = interpolate(from: 0.0, to: track.width * 2.0, value: animationValue)
    return CGRect(x: track.minX - track.width + progress, y: track.minY, width: track.width, height: track.height)
}
