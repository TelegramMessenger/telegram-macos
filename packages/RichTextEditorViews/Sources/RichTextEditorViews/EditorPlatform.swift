import Foundation
import LoomCore; import LoomUI; import PlatformServices

extension LoomCoreTextBackend.Label.Span {
    var hasAttachment: Bool {
        #if os(macOS) && !LOOM_PORTABLE
        return attachment != nil
        #else
        return spacer != nil
        #endif
    }

    mutating func attach(_ value: AnyObject?) {
        #if os(macOS) && !LOOM_PORTABLE
        func native<Value>(_ value: AnyObject?) -> Value? { value as? Value }
        attachment = native(value)
        #endif
    }
}

extension LoomCoreTextBackend.Label {
    var inkMetrics: TextLineMetrics {
        #if os(macOS)
        return Platform.current.textStyles.metrics(of: bridged)
        #else
        let ink = line.metrics
        return TextLineMetrics(width: ink.width, ascent: ink.ascent, descent: ink.descent, leading: ink.leading)
        #endif
    }
}

extension LoomFont {
    #if os(macOS)
    var hasColorGlyphs: Bool { Platform.current.textStyles.isColorGlyphFont(self) }
    #endif

    func styled(bold: Bool? = nil, italic: Bool? = nil, weight: LoomFontWeight? = nil) -> LoomFont {
        #if os(macOS)
        return .attribute(Platform.current.textStyles.font(self, bold: bold, italic: italic, weight: weight?.rawValue)) ?? self
        #else
        var face = face
        if let bold { face.weight = bold ? .bold : .regular }
        if let italic { face.isItalic = italic }
        if let weight { face.weight = weight }
        return face == self.face ? self : LoomFont(face: face, size: pointSize)
        #endif
    }
}

extension LoomImage {
    var attachmentPicture: AnyObject? {
        #if os(macOS) && !LOOM_PORTABLE
        return nsImage
        #else
        return cgImage
        #endif
    }
}

extension LoomContextInk {
    var attachmentPicture: AnyObject? { attachmentImage()?.attachmentPicture }
}
