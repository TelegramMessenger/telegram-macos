import AppKit
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

func makeButtonTestView(_ source: String, windows: inout [NSWindow], size: NSSize = NSSize(width: 240, height: 120),
                        theme: LoomTheme = .light, prelude: String? = LoomPrelude.telegram) throws -> LoomView {
    let document = try LoomCompiler.compile(source, prelude: prelude)
    let frame = NSRect(origin: .zero, size: size)
    let view = LoomView(document: try Document(data: document.encoded()), theme: theme, frame: frame)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = view
    windows.append(window)
    view.updateNow()
    return view
}

func mouse(_ type: NSEvent.EventType, at element: Element, in view: LoomView, dx: CGFloat = 0) -> NSEvent {
    let rect = view.rect(of: element)
    let point = view.convert(NSPoint(x: rect.midX + dx, y: rect.midY), to: nil)
    return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                              windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
