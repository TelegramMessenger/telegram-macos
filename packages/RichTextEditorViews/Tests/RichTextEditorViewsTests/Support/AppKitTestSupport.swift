import Colors
import AppKit
import LoomAppKit
import LoomCore
import LoomUI
import PlatformFormulaMac
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore
import SwiftMath
import XCTest

typealias TestHostView = NSView
typealias TestWindow = NSWindow
typealias TestScrollView = NSScrollView
typealias TestEvent = NSEvent

private let preparedPlatform: Void = {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    RichTextFormulaRenderer.render = { latex, fontSize, color in
        guard let rendered = MTMathRenderer.render(latex: latex, fontSize: fontSize, mode: .text, fonts: MacFormulaFonts.shared) else {
            return nil
        }
        return RichTextFormulaRenderResult(image: rendered.drawing.image(color: color.nsColor), size: rendered.size, descent: rendered.descent)
    }
}()

func prepareTestPlatform() { _ = preparedPlatform }

func makeTestWindow() -> NSWindow {
    NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
}

func moveContent(of window: NSWindow, by offset: CGPoint) { window.contentView?.setBoundsOrigin(offset) }

func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint = .zero, clicks: Int = 1, in window: NSWindow?) -> NSEvent {
    let types: [PlatformEventKind: NSEvent.EventType] = [.mouseDown: .leftMouseDown, .mouseDragged: .leftMouseDragged, .mouseUp: .leftMouseUp, .rightMouseDown: .rightMouseDown]
    return NSEvent.mouseEvent(with: types[kind]!, location: point, modifierFlags: [], timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                              context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
}

func keyEvent(_ characters: String, code: UInt16, shift: Bool = false, in window: NSWindow?) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                     windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                     isARepeat: false, keyCode: code)!
}

@available(macOS 12, *)
func sendKey(_ event: NSEvent, to canvas: DocumentCanvasSession) { canvas.view.keyDown(with: event) }

func inEveryAppearance(_ body: () -> Void) throws {
    for name in [NSAppearance.Name.aqua, .darkAqua] { try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance(body) }
}

func georgia(size: CGFloat) -> LoomFont? { LoomFont.named("Georgia", size: size) }

final class CountingLayer: SimpleLayer {
    var placements = 0
    var visibilityWrites = 0
    override var frame: CGRect { didSet { placements += 1 } }
    override var isHidden: Bool { didSet { visibilityWrites += 1 } }
}

@available(macOS 12, *)
extension AppKitTestCase {
    func snapshot(_ session: DocumentCanvasSession) -> NSBitmapImageRep { snapshot(session.view) }

    func snapshot(_ view: NSView) -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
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
