import Cocoa
import TGUIKit
import TelegramCore
import ThemeSettings
import Postbox
import SwiftSignalKit
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import GeneralRows
import InputDataUI
import AlertsUI
import LocalAnimations
import TelegramIconsTheme
import TelegramMediaUtils

public class WallpaperPatternView : Control {
    private var backgroundView: BackgroundView?
    public let imageView = TransformImageView()
    public let checkbox: ImageView = ImageView()
    private let emptyTextView = TextView()
    fileprivate(set) var pattern: Wallpaper?
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
        
        addSubview(imageView)
        addSubview(checkbox)
        checkbox.image = theme.icons.chatGroupToggleSelected
        checkbox.sizeToFit()
        checkbox.isAccessibilityDecorative = true
        self.layer?.cornerRadius = 12

        emptyTextView.userInteractionEnabled = false
        emptyTextView.isSelectable = false
        emptyTextView.isAccessibilityDecorative = true
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        return isAccessibilityElement() ? .radioButton : super.accessibilityRole()
    }

    public override func accessibilityValue() -> Any? {
        return NSNumber(value: !checkbox.isHidden)
    }

    public override func isAccessibilitySelected() -> Bool {
        return !checkbox.isHidden
    }
    
    public override func layout() {
        super.layout()
        imageView.frame = bounds
        emptyTextView.center()
        checkbox.setFrameOrigin(NSMakePoint(frame.width - checkbox.frame.width - 5, 5))
        backgroundView?.frame = bounds
    }
    
    public func update(with pattern: Wallpaper?, isSelected: Bool, account: Account, colors: [NSColor], rotation: Int32?) {
        checkbox.isHidden = !isSelected
        self.pattern = pattern
        

        let layout = TextViewLayout(.initialize(string: strings().chatWPPatternNone, color: colors.first!.brightnessAdjustedColor, font: .normal(.title)))
        layout.measure(width: 80)
        emptyTextView.update(layout)
        
        if let pattern = pattern {
            
            self.backgroundView?.removeFromSuperview()
            self.backgroundView = nil
            
            emptyTextView.isHidden = true
            imageView.isHidden = false
            
            let emptyColor: TransformImageEmptyColor
            if colors.count > 1 {
                let colors = colors.map {
                    return $0.withAlphaComponent($0.alpha == 0 ? 0.5 : $0.alpha)
                }
                emptyColor = .gradient(colors: colors, intensity: colors.first!.alpha, rotation: nil)
            } else if let color = colors.first {
                emptyColor = .color(color)
            } else {
                emptyColor = .color(NSColor(rgb: 0xd6e2ee, alpha: 0.5))
            }
            
            let arguments = TransformImageArguments(corners: ImageCorners(radius: 12), imageSize: pattern.dimensions.aspectFilled(NSMakeSize(300, 300)), boundingSize: bounds.size, intrinsicInsets: NSEdgeInsets(), emptyColor: emptyColor)
            
            imageView.set(arguments: arguments)
            switch pattern {
            case let .file(_, file, _, _, _):
                var representations:[TelegramMediaImageRepresentation] = []
                if let dimensions = file.dimensions {
                    representations.append(TelegramMediaImageRepresentation(dimensions: dimensions, resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                } else {
                    representations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 300, height: 300), resource: file.resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                
                let updateImageSignal = chatWallpaper(account: account, representations: representations, file: file, mode: .thumbnail, isPattern: true, autoFetchFullSize: true, scale: backingScaleFactor, isBlurred: false, synchronousLoad: false, drawPatternOnly: false)
                
                
                imageView.setSignal(signal: cachedMedia(media: file, arguments: arguments, scale: backingScaleFactor), clearInstantly: false)
                 
                 if !imageView.isFullyLoaded {
                     imageView.setSignal(updateImageSignal, animate: true, cacheImage: { result in
                         cacheMedia(result, media: file, arguments: arguments, scale: System.backingScale)
                     })
                 }
                
            default:
                break
            }
        } else {
            emptyTextView.isHidden = false
            imageView.isHidden = true
            if self.backgroundView == nil {
                let bg = BackgroundView(frame: bounds)
                self.backgroundView = bg
                addSubview(bg, positioned: .above, relativeTo: imageView)
            }
            if colors.count > 1 {
                backgroundView?.backgroundMode = .gradient(colors: colors, rotation: rotation)
            } else {
                backgroundView?.backgroundMode = .color(color: colors[0])
            }
        }
       
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
