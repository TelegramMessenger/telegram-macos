import Cocoa
import TGUIKit

struct GiftBuilderAppearanceReveal {
    static let duration: Double = 0.9
    static let feather: CGFloat = 70
    let center: CGPoint
    let size: CGSize
    let startTime: CFTimeInterval

    func makeMask(frame: CGRect, completion: @escaping () -> Void) -> CALayer {
        let localCenter = CGPoint(x: center.x - frame.minX, y: center.y - frame.minY)
        let far = hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y))
        let mask = CALayer()
        mask.contents = Self.revealDisc
        mask.position = localCenter
        let radius = (far + Self.feather) / 0.78
        mask.bounds = NSMakeRect(0, 0, radius * 2, radius * 2)
        let animation = CAKeyframeAnimation(keyPath: "bounds")
        animation.values = (0...30).map { step -> NSValue in
            let progress = 1 - pow(1 - Double(step) / 30, 2)
            let radius = max(0.01, (far + Self.feather) * CGFloat(progress)) / 0.78
            return NSValue(rect: NSMakeRect(0, 0, radius * 2, radius * 2))
        }
        animation.duration = Self.duration
        animation.beginTime = mask.convertTime(startTime, from: nil)
        animation.fillMode = .backwards
        animation.calculationMode = .linear
        animation.delegate = CALayerAnimationDelegate(completion: { _ in completion() })
        mask.add(animation, forKey: "giftBuilder.reveal")
        return mask
    }

    private static let revealDisc: CGImage? = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: [NSColor.white.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor] as CFArray, locations: [0, 0.78, 1]) else { return nil }
        context.drawRadialGradient(gradient, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
        return context.makeImage()
    }()
}
