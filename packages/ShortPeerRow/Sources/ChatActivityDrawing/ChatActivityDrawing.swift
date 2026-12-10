import Cocoa
import TGUIKit
import ChatActivityGeometry

private func generateTextAnimatedImage(_ animationValue:CGFloat, color:UInt32) -> CGImage {
    return generateImage(NSMakeSize(26, 20), contextGenerator: { (size, context) in
        context.clear(NSMakeRect(0,0,size.width, size.height))
        for dot in typingDotsFrame(animationValue) {
            context.setFillColor(NSColor(color, dot.alpha).cgColor)
            context.fillEllipse(in: dot.rect)
        }
    })!

}

private func generateRecordingAnimatedImage(_ animationValue:CGFloat, color:UInt32) -> CGImage {
    return generateImage(NSMakeSize(26, 20), contextGenerator: { (size, context) in
        context.clear(NSMakeRect(0,0,size.width, size.height))
        context.setStrokeColor(NSColor(color).cgColor)
        context.setLineCap(.round)
        context.setLineWidth(3)
        for arc in recordingArcsFrame(animationValue) {
            context.setAlpha(arc.alpha)
            context.beginPath()
            context.addArc(center: recordingActivityArcCenter, radius: arc.radius, startAngle: -recordingActivityArcAngle, endAngle: recordingActivityArcAngle, clockwise: false)
            context.strokePath()
        }
    })!

}

private func generateChoosingStickerAnimatedImage(_ animationValue:CGFloat, color:NSColor) -> CGImage {
    return generateImage(choosingStickerActivitySize, contextGenerator: { (size, context) in
        context.clear(size.bounds)
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        let frame = choosingStickerFrame(animationValue)
        context.strokeEllipse(in: frame.leftEye)
        context.fillEllipse(in: frame.leftPupil)
        context.strokeEllipse(in: frame.rightEye)
        context.fillEllipse(in: frame.rightPupil)
    })!

}

private func generateUploadFileAnimatedImage(_ animationValue:CGFloat, backgroundColor:UInt32, foregroundColor: UInt32) -> CGImage {
    return generateImage(NSMakeSize(26, 20), contextGenerator: { (size, context) in
        context.clear(NSMakeRect(0,0,size.width, size.height))
        let track = uploadingActivityTrack
        context.setFillColor(NSColor(backgroundColor).cgColor)
        context.addPath(CGPath(roundedRect: track, cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.closePath()
        context.fillPath()
        context.setFillColor(NSColor(foregroundColor, 0.3).cgColor)
        context.addPath(CGPath(roundedRect: track, cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.closePath()
        context.fillPath()
        context.setFillColor(NSColor(foregroundColor, 1.0).cgColor)
        context.setBlendMode(.sourceIn)
        context.addPath(CGPath(roundedRect: uploadingBarFrame(animationValue), cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.closePath()
        context.fillPath()
    })!
}

public func recordVoiceActivityAnimation(_ color: NSColor) -> [CGImage] {
    var steps:[CGImage] = []

    for i in 0 ..< 42 {
        steps.append(generateRecordingAnimatedImage( CGFloat(i) / 42, color: color.rgb))
    }
    return steps
}

public func choosingStickerActivityAnimation(_ color: NSColor) -> [CGImage] {
    var steps:[CGImage] = []
    for i in 0 ..< 120 {
        steps.append(generateChoosingStickerAnimatedImage( CGFloat(i) / 120, color: color))
    }
    return steps
}

public func uploadFileActivityAnimation(_ foregroundColor: NSColor, _ backgroundColor: NSColor) -> [CGImage] {
    var steps:[CGImage] = []

    for i in 0 ..< 105 {
        steps.append(generateUploadFileAnimatedImage( CGFloat(i) / 105, backgroundColor: backgroundColor.rgb, foregroundColor: foregroundColor.rgb))
    }
    return steps
}

public func textActivityAnimation(_ color: NSColor) -> [CGImage] {
    var steps:[CGImage] = []

    for i in 0 ..< 42 {
        steps.append(generateTextAnimatedImage( CGFloat(i) / 42, color: color.rgb))
    }
    return steps
}
