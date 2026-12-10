import Cocoa
import Foundation
import LoomCore
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import MediaPlayerCore
import TelegramTheme
import TGUIKit

public enum PremiumDemoPhone {
    public static var image: CGImage {
        return TelegramThemeHooks.shared.image(.iconPremiumIphone).precomposed()
    }

    public static let imageMetrics: (pixelWidth: Int, pixelHeight: Int, scale: CGFloat) = {
        let image = PremiumDemoPhone.image
        return (image.width, image.height, image.scale)
    }()

    public static let size = NSSize(width: CGFloat(imageMetrics.pixelWidth) / imageMetrics.scale,
                                    height: CGFloat(imageMetrics.pixelHeight) / imageMetrics.scale)
}

public struct PremiumDemoGeometry {
    static let videoSize = NSMakeSize(1170, 1754)

    public let phone: CGRect
    public let video: CGRect

    public init(area: NSSize, phone size: NSSize, position: PremiumDemoPosition) {
        let videoSize = PremiumDemoGeometry.videoSize.aspectFitted(NSMakeSize(size.width - 22, size.height - 22))
        let x = CGFloat(roundf(Float((area.width - size.width) / 2.0)))
        switch position {
        case .top:
            phone = CGRect(x: x, y: 20, width: size.width, height: size.height)
            video = CGRect(x: x + 11, y: 31, width: videoSize.width, height: videoSize.height)
        case .bottom:
            let y = area.height - size.height - 20
            phone = CGRect(x: x, y: y, width: size.width, height: size.height)
            video = CGRect(x: x + 11, y: y + size.height - videoSize.height - 11, width: videoSize.width, height: videoSize.height)
        }
    }
}

public final class PremiumFeatureSlideView: NSView {
    private let decoration: (NSView & PremiumDecorationProtocol)?
    private let demo = PremiumDemoVideo()
    private let position: PremiumDemoPosition
    private let phone: NSSize
    private let playback = MetaDisposable()
    private var appeared = false

    private let decorationName: String

    public init(position: PremiumDemoPosition, decoration name: String, phone: NSSize) {
        self.position = position
        self.decorationName = name
        self.phone = phone
        switch name {
        case "dataRain":
            self.decoration = DataRainView() ?? SwirlStarsView(frame: .zero)
        case "swirlStars":
            self.decoration = SwirlStarsView(frame: .zero)
        case "fasterStars":
            self.decoration = FasterStarsView(frame: .zero)
        case "badgeStars":
            self.decoration = BadgeStarsView(frame: .zero)
        case "hello":
            self.decoration = HelloView(frame: .zero)
        default:
            self.decoration = nil
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        if let decoration = self.decoration {
            addSubview(decoration)
        }
        switch position {
        case .top:
            demo.view.positionFlags = [.top, .left, .right]
        case .bottom:
            demo.view.positionFlags = [.bottom, .left, .right]
        }
        addSubview(demo.view)
    }

    public func setup(context: any AccountContextProtocol, video: TelegramMediaFile?) {
        demo.setup(context: context, video: video)
        if decorationName == "fasterStars", let status = demo.status {
            observe(status)
        }
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        playback.dispose()
    }

    public override var isFlipped: Bool {
        return true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        decoration?.frame = bounds
        needsLayout = true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    private func observe(_ status: Signal<MediaPlayerStatus, NoError>) {
        playback.set((status |> deliverOnMainQueue).start(next: { [weak self] status in
            if status.timestamp > 8.0 {
                self?.decoration?.resetAnimation()
            } else if status.timestamp > 0.85 {
                self?.decoration?.startAnimation()
            }
        }))
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateAppearance()
    }

    public override func layout() {
        super.layout()
        decoration?.frame = bounds
        let geometry = PremiumDemoGeometry(area: bounds.size, phone: phone, position: position)
        demo.view.frame = geometry.video
        updateAppearance()
    }

    private func updateAppearance() {
        decoration?.frame = bounds
        let visible = superview != nil && !bounds.isEmpty
        if visible, !appeared {
            appeared = true
            decoration?.setVisible(true)
        } else if superview == nil, appeared {
            appeared = false
            decoration?.setVisible(false)
        }
    }
}

final class PremiumFeatureNativeControl: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }
}
