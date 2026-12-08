import Cocoa
import SwiftSignalKit
import ColorPalette
import IdentifiedEquatable

private var _theme:Atomic<PresentationTheme> = Atomic(value: defaultPresentation)
private let presentationThemeUpdates = ValuePipe<PresentationTheme>()

public var presentationThemeSignal: Signal<PresentationTheme, NoError> {
    return presentationThemeUpdates.signal()
}

private func defaultPresentationImage(_ name: String) -> NSImage {
    if let image = NSImage(named: name) {
        return image
    }
    let image = NSImage(size: NSSize(width: 1, height: 1))
    image.lockFocus()
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: 1, height: 1).fill()
    image.unlockFocus()
    return image
}

private let defaultPresentation = PresentationTheme(colors: whitePalette, search: SearchTheme(.grayBackground, defaultPresentationImage("Icon_SearchField").precomposed(), defaultPresentationImage("Icon_SearchClear").precomposed(), {localizedString("SearchField.Search")}, .text, .grayText), inputTheme: .init(quote: .init(foreground: .init(main: NSColor.accent), icon: defaultPresentationImage("Icon_Quote"), collapse: defaultPresentationImage("Icon_Quote_Collapse"), expand: defaultPresentationImage("Icon_Quote_Expand")), indicatorColor: NSColor.accent, backgroundColor: NSColor.grayBackground, selectingColor: NSColor.selectText, textColor: NSColor.textColor, accentColor: NSColor.accent, grayTextColor: NSColor.grayText, fontSize: 13))



public var presentation:PresentationTheme {
    // Read-only access under the lock: `modify {$0}` would redundantly re-store the value (a
    // retain/release) on every read, and this is read on nearly every cell layout/draw.
    return _theme.with {$0}
}

public func updateTheme(_ theme:PresentationTheme) {
    assertOnMainThread()
    _ = _theme.swap(theme)
    presentationThemeUpdates.putNext(theme)
}

open class PresentationTheme : ValueEquatable {
    
    public let colors:ColorPalette
    public let search: SearchTheme
    public let inputTheme: InputViewTheme
    public let contentFilter: ContentFilter
    public let fonts: ThemeFonts
    
    public let resourceCache = PresentationsResourceCache()
    
    public init(colors: ColorPalette, search: SearchTheme, inputTheme: InputViewTheme, contentFilter: ContentFilter = .none, fonts: ThemeFonts = ThemeFonts()) {
        self.colors = colors
        self.search = search
        self.inputTheme = inputTheme
        self.contentFilter = contentFilter
        self.fonts = fonts
    }
    
    public static var current: PresentationTheme {
        return presentation
    }
    
    public func isValueEqual(to rhs: PresentationTheme) -> Bool {
    
        let lhs = self
        // Dispatch via an overridable instance method so subclasses
        // (TelegramPresentationTheme) can define value-based equality —
        // a `static func ==` on a subclass would only shadow this one and
        // never be called when the call site sees the parent's type.
        return lhs.isEqual(rhs)
    }

    open func isEqual(_ other: PresentationTheme) -> Bool {
        return self === other
    }
}


public extension PresentationTheme {
    var appearance: NSAppearance {
        return colors.appearance
    }
}
