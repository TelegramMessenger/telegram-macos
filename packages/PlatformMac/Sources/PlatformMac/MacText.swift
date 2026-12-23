import BoundedMemory
import CoreText
import Foundation
import PlatformServices

enum MacText {
    static func pdf(_ text: NSAttributedString, layout: PlatformPDFLayout) -> Data? {
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: layout.page)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return nil }
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: page.insetBy(dx: layout.margin, dy: layout.margin), transform: nil)
        var offset = 0
        var pages = 0
        repeat {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard text.length == 0 || visible.length > 0, pages < layout.maximumPages else { context.closePDF(); return nil }
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.endPDFPage()
            offset += visible.length
            pages += 1
            guard data.length <= layout.maximumBytes else { context.closePDF(); return nil }
        } while offset < text.length
        context.closePDF()
        return data.length <= layout.maximumBytes ? data as Data : nil
    }
}

private final class TextSpace {
    static let contexts = CallbackContexts<TextSpace>()
    let ascent: CGFloat
    let descent: CGFloat
    let width: CGFloat

    init(ascent: CGFloat, descent: CGFloat, width: CGFloat) {
        (self.ascent, self.descent, self.width) = (ascent, descent, width)
    }
}

public extension CTRunDelegate {
    static func space(ascent: CGFloat, descent: CGFloat, width: CGFloat) -> CTRunDelegate? {
        let token = TextSpace.contexts.register(TextSpace(ascent: ascent, descent: descent, width: width))
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { TextSpace.contexts.remove(BMContextToken($0)) },
                                               getAscent: { TextSpace.contexts.value(BMContextToken($0))?.ascent ?? 0 },
                                               getDescent: { TextSpace.contexts.value(BMContextToken($0))?.descent ?? 0 },
                                               getWidth: { TextSpace.contexts.value(BMContextToken($0))?.width ?? 0 })
        guard let delegate = CTRunDelegateCreate(&callbacks, BMContextFromToken(token)) else {
            TextSpace.contexts.remove(token)
            return nil
        }
        return delegate
    }
}
