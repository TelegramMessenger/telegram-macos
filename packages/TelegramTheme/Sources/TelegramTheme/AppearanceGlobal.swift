import IdentifiedEquatable
import Cocoa
import FoundationUtils
import TelegramCore
import Localization
import Postbox
import SwiftSignalKit
import TGUIKit

public final class Appearance : ValueEquatable {
    public let language: TelegramLocalization
    public var presentation: TelegramPresentationTheme
    public init(language: TelegramLocalization, presentation: TelegramPresentationTheme) {
        self.language = language
        self.presentation = presentation
    }
    
    public var languageCode: String {
        return language.baseLanguageCode.replacingOccurrences(of: "-raw", with: "")
    }
    
    public var locale: Locale {
        return Locale(identifier: appAppearance.language.languageCode)
    }
}

extension Appearance {
    public func isValueEqual(to rhs: Appearance) -> Bool {
        let lhs = self
        return lhs.language === rhs.language && lhs.presentation === rhs.presentation
    }
}

public var theme: TelegramPresentationTheme {
    if let presentation = presentation as? TelegramPresentationTheme {
        return presentation
    }
    TelegramThemeHooks.shared.setDefaultTheme(nil)
    return presentation as! TelegramPresentationTheme
}

public var redActionButton: ControlStyle {
    return ControlStyle(font: NSFont.normal(.title), foregroundColor: theme.colors.redUI)
}

public func continuousRoundedRectPath(_ rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    let minSide = min(rect.width, rect.height)
    guard cornerRadius > 0, minSide > 0 else {
        return CGPath(rect: rect, transform: nil)
    }
    let limit = minSide / (2.0 * 1.5286649465560913)
    if cornerRadius > limit {
        let clamped = min(cornerRadius, minSide / 2.0)
        return CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
    }
    let r = cornerRadius
    let c0: CGFloat = 1.5286649465560913 * r
    let c1: CGFloat = 1.0884900093078613 * r
    let c2: CGFloat = 0.8684070110321045 * r
    let p1x: CGFloat = 0.6314939856529236 * r
    let p1y: CGFloat = 0.07491140067577362 * r
    let c3x: CGFloat = 0.3728240132331848 * r
    let c3y: CGFloat = 0.16906000673770905 * r
    let x0 = rect.minX
    let y0 = rect.minY
    let x1 = rect.maxX
    let y1 = rect.maxY

    let path = CGMutablePath()
    path.move(to: CGPoint(x: x0 + c0, y: y0))
    path.addLine(to: CGPoint(x: x1 - c0, y: y0))
    path.addCurve(to: CGPoint(x: x1 - p1x, y: y0 + p1y), control1: CGPoint(x: x1 - c1, y: y0), control2: CGPoint(x: x1 - c2, y: y0))
    path.addCurve(to: CGPoint(x: x1 - p1y, y: y0 + p1x), control1: CGPoint(x: x1 - c3x, y: y0 + c3y), control2: CGPoint(x: x1 - c3y, y: y0 + c3x))
    path.addCurve(to: CGPoint(x: x1, y: y0 + c0), control1: CGPoint(x: x1, y: y0 + c2), control2: CGPoint(x: x1, y: y0 + c1))
    path.addLine(to: CGPoint(x: x1, y: y1 - c0))
    path.addCurve(to: CGPoint(x: x1 - p1y, y: y1 - p1x), control1: CGPoint(x: x1, y: y1 - c1), control2: CGPoint(x: x1, y: y1 - c2))
    path.addCurve(to: CGPoint(x: x1 - p1x, y: y1 - p1y), control1: CGPoint(x: x1 - c3y, y: y1 - c3x), control2: CGPoint(x: x1 - c3x, y: y1 - c3y))
    path.addCurve(to: CGPoint(x: x1 - c0, y: y1), control1: CGPoint(x: x1 - c2, y: y1), control2: CGPoint(x: x1 - c1, y: y1))
    path.addLine(to: CGPoint(x: x0 + c0, y: y1))
    path.addCurve(to: CGPoint(x: x0 + p1x, y: y1 - p1y), control1: CGPoint(x: x0 + c1, y: y1), control2: CGPoint(x: x0 + c2, y: y1))
    path.addCurve(to: CGPoint(x: x0 + p1y, y: y1 - p1x), control1: CGPoint(x: x0 + c3x, y: y1 - c3y), control2: CGPoint(x: x0 + c3y, y: y1 - c3x))
    path.addCurve(to: CGPoint(x: x0, y: y1 - c0), control1: CGPoint(x: x0, y: y1 - c2), control2: CGPoint(x: x0, y: y1 - c1))
    path.addLine(to: CGPoint(x: x0, y: y0 + c0))
    path.addCurve(to: CGPoint(x: x0 + p1y, y: y0 + p1x), control1: CGPoint(x: x0, y: y0 + c1), control2: CGPoint(x: x0, y: y0 + c2))
    path.addCurve(to: CGPoint(x: x0 + p1x, y: y0 + p1y), control1: CGPoint(x: x0 + c3y, y: y0 + c3x), control2: CGPoint(x: x0 + c3x, y: y0 + c3y))
    path.addCurve(to: CGPoint(x: x0 + c0, y: y0), control1: CGPoint(x: x0 + c2, y: y0), control2: CGPoint(x: x0 + c1, y: y0))
    path.closeSubpath()
    return path
}

public func generateSettingsIcon(_ icon: CGImage) -> CGImage {
    return generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setFillColor(.white)
        ctx.addPath(continuousRoundedRectPath(size.bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5.9))
        ctx.fillPath()
        ctx.draw(icon, in: CGRect(origin: CGPoint(), size: size))
    }, scale: System.backingScale)!
}

public func monochromeIcon(_ icon: CGImage) -> CGImage {
    let bounds = CGRect(x: 0, y: 0, width: icon.width, height: icon.height)
    guard let context = CGContext(data: nil, width: icon.width, height: icon.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return icon
    }
    context.draw(icon, in: bounds)
    return context.makeImage() ?? icon
}

public var blueActionButton: ControlStyle {
    return ControlStyle(font: NSFont.normal(.title), foregroundColor: theme.colors.accent)
}

public var appAppearance:Appearance {
    return Appearance(language: appCurrentLanguage, presentation: theme)
}

private final class AppearanceDayContext {
    static let shared = AppearanceDayContext()
    
    let day: ValuePromise<Int32>
    private var observers: [NSObjectProtocol] = []
    private var timer: SwiftSignalKit.Timer?
    
    private init() {
        self.day = ValuePromise(AppearanceDayContext.currentDay(), ignoreRepeated: true)
        let day = self.day
        let update: () -> Void = {
            day.set(AppearanceDayContext.currentDay())
        }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            self.observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil, using: { _ in
                update()
            }))
        }
        let timer = SwiftSignalKit.Timer(timeout: 60.0, repeat: true, completion: update, queue: resourcesQueue)
        self.timer = timer
        timer.start()
    }
    
    private static func currentDay() -> Int32 {
        var now: time_t = time_t(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        var timeinfo: tm = tm()
        localtime_r(&now, &timeinfo)
        return timeinfo.tm_year * 1000 + timeinfo.tm_yday
    }
}

public var appearanceSignal:Signal<Appearance, NoError> {
    
    let updateSignal = AppearanceDayContext.shared.day.get() |> map { _ in true }
    
    return combineLatest(languageSignal, themeSignal, updateSignal |> deliverOnMainQueue) |> map {
        return Appearance(language: $0.0, presentation: $0.1)
    }
}

public final class AppearanceWrapperEntry<E>: ValueComparable, ValueEquatable, Identifiable where E: Comparable, E:Identifiable {
    public let entry: E
    public let appearance: Appearance
    public init(entry: E, appearance: Appearance) {
        self.entry = entry
        self.appearance = appearance
    }
    public var stableId: E.T {
        return entry.stableId
    }
}

extension AppearanceWrapperEntry {
    public func isValueEqual(to rhs: AppearanceWrapperEntry<E>) -> Bool {
        let lhs = self
        return lhs.entry == rhs.entry && lhs.appearance == rhs.appearance
    }
}
extension AppearanceWrapperEntry {
    public func isValueLess(than rhs: AppearanceWrapperEntry<E>) -> Bool {
        let lhs = self
        return lhs.entry < rhs.entry
    }
}

