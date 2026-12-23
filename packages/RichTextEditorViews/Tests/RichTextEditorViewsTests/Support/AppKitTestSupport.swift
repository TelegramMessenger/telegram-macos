import Colors
import AppKit
import PlatformFormulaMac
@testable import RichTextEditorViews
import RichTextEditorCore
import SwiftMath
import XCTest

@available(macOS 12, *)
class AppKitTestCase: XCTestCase {
    private static let boot: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        RichTextFormulaRenderer.render = { latex, fontSize, color in
            guard let rendered = MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: .text, fonts: MacFormulaFonts.shared) else {
                return nil
            }
            return RichTextFormulaRenderResult(image: rendered.drawing.image(color: color.nsColor), size: rendered.size, descent: rendered.descent)
        }
    }()
    override func setUp() { super.setUp(); _ = AppKitTestCase.boot }

    func snapshot(_ session: DocumentCanvasSession) -> NSBitmapImageRep { snapshot(session.view) }

    func snapshot(_ view: NSView) -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    func image(of size: CGSize, fill: NSColor = .systemTeal) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        fill.setFill()
        NSRect(origin: .zero, size: size).fill()
        img.unlockFocus()
        return img
    }

    func host(_ blocks: [ParagraphBlock]) -> (DocumentCanvasSession, NSWindow) {
        host(blocks: blocks.map { .paragraph($0) })
    }

    func host(blocks: [Block]) -> (DocumentCanvasSession, NSWindow) {
        let v = DocumentCanvasSession()
        v.setBlocks(blocks, width: 400)
        let win = hostInWindow(v)
        v.layoutSubtreeIfNeeded()
        return (v, win)
    }

    @discardableResult
    func hostInWindow(_ session: DocumentCanvasSession) -> NSWindow { hostInWindow(session.view) }

    @discardableResult
    func hostInWindow(_ view: NSView) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView?.addSubview(view)
        view.frame = w.contentView!.bounds
        w.makeFirstResponder(view)
        return w
    }
}

extension NSBitmapImageRep {
    func shows(_ color: NSColor, in rect: CGRect, tolerance: CGFloat = 0.12) -> Bool {
        let scale = CGFloat(pixelsWide) / size.width, area = rect.applying(.init(scaleX: scale, y: scale)).integral
        guard let wanted = color.usingColorSpace(.sRGB), let picture = converting(to: .sRGB, renderingIntent: .default) else { return false }
        return stride(from: Int(area.minY), to: min(Int(area.maxY), pixelsHigh), by: 1).contains { y in
            stride(from: Int(area.minX), to: min(Int(area.maxX), pixelsWide), by: 1).contains { x in
                guard let pixel = picture.colorAt(x: x, y: y) else { return false }
                return abs(pixel.redComponent - wanted.redComponent) < tolerance && abs(pixel.greenComponent - wanted.greenComponent) < tolerance
                    && abs(pixel.blueComponent - wanted.blueComponent) < tolerance && abs(pixel.alphaComponent - wanted.alphaComponent) < tolerance
            }
        }
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func box(containingGlobal pos: Int) -> (box: CanvasBlock, local: Int)? {
        for box in boxes where pos >= box.textStart && pos <= box.textStart + box.textLength {
            return (box, pos - box.textStart)
        }
        return nil
    }

    func setParagraphs(_ paragraphs: [ParagraphBlock], width: CGFloat) {
        setBlocks(paragraphs.map { .paragraph($0) }, width: width)
    }

    func currentParagraphs() -> [ParagraphBlock] {
        boxes.compactMap { ($0 as? BlockBox)?.currentParagraph() }
    }

    func mediaBoxesInSelection<T: CanvasBlock>(of type: T.Type) -> [T] {
        guard selFrom != selTo else { return [] }
        return boxes.compactMap { box in
            guard let media = box as? T, selFrom <= media.nodeStart, media.nodeStart < selTo else { return nil }
            return media
        }
    }
}

extension PlatformColor {
    static let purple = PlatformColor(NSColor.purple)
    static let red = PlatformColor(NSColor.red)
    static let blue = PlatformColor(NSColor.blue)
}
