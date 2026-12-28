import AppKit
@testable import LoomCore
@testable import LoomUI
import XCTest

typealias TestWindow = NSWindow
typealias TestHostView = NSView
typealias TestControl = LoomNativeControl
typealias TestMouse = NSEvent.EventType
typealias TestModifiers = NSEvent.ModifierFlags

func makeTestWindow(showing view: TestHostView, titled: Bool = false) -> TestWindow {
    let window = NSWindow(contentRect: view.frame, styleMask: titled ? [.titled] : [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    return window
}

func closeTestWindow(_ window: TestWindow, detach: Bool = false) {
    if detach { window.contentView = nil }
    window.close()
}

func makeNativeInputContext() -> LoomUIContext { RichInputRowTests.context { _ in } }

enum OffscreenWindow { case hidden, orderedFront }

func mountTestView(_ view: LoomView, windows: inout [NSWindow], sRGB: Bool = false, space: NSColorSpace? = nil, offscreen: OffscreenWindow? = nil, adoptingBacking: Bool = false) -> LoomView {
    let frame = offscreen == nil ? view.frame : CGRect(origin: CGPoint(x: -12000, y: -12000), size: view.bounds.size)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: offscreen == nil && !adoptingBacking)
    window.isReleasedWhenClosed = false
    if let colorSpace = sRGB ? .sRGB : space { window.colorSpace = colorSpace }
    if adoptingBacking { view.adoptBacking(of: window) }
    window.contentView = view
    if offscreen == .orderedFront { window.orderFrontRegardless() }
    windows.append(window)
    view.updateNow()
    return view
}

func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
    try XCTUnwrap(view.glassLayer(id: id) ?? view.attachmentLayers(id: id).lazy.compactMap(\.rustGlassLayer).first ?? view.attachmentLayer(id: id) as? LoomLayer, id)
}

func glyphs(_ view: LoomView) -> [CALayer] {
    var result: [CALayer] = []
    view.runtime.root.forEachDescendant { if $0.kind == .text { result += displayLayers(view, $0) } }
    return result
}

func displayLayers(_ view: LoomView, _ element: Element) -> [CALayer] { view.rustPage?.layers(of: [element])[ObjectIdentifier(element)] ?? [] }

func paintLayers(_ view: LoomView, _ id: String, includingMasks: Bool = false) -> [CALayer] {
    let roots = view.showsRustRows ? view.attachmentLayers(id: id) : [view.attachmentLayer(id: id)].compactMap { $0 }
    func collect(_ layer: CALayer) -> [CALayer] {
        let children = (layer.sublayers ?? []).flatMap(collect)
        return [layer] + children + (includingMasks ? layer.mask.map(collect) ?? [] : [])
    }
    return roots.flatMap(collect)
}

func renderedGradient(_ view: LoomView, _ id: String) throws -> CAGradientLayer {
    try XCTUnwrap(paintLayers(view, id).compactMap { $0 as? CAGradientLayer }.first, id)
}

func chartLayer(_ view: LoomView, _ id: String, _ kind: NodeKind) -> CALayer? {
    guard view.element(id: id)?.kind == kind else { return nil }
    return paintLayers(view, id).first
}

func text(_ view: LoomView, prefix: String) throws -> Element {
    let label = try XCTUnwrap(view.elements(where: { $0.kind == .text && $0.style.text.hasPrefix(prefix) }, limit: 1).first, prefix)
    guard label.style.selectable, view.rustOnly, view.rustDeferredLayout, let page = view.rustPage else { return label }
    let point = CGPoint(x: label.frame.midX, y: label.frame.midY)
    guard let hit = page.text(at: point), hit.element.node == label.node, hit.element.style.text == label.style.text else { return label }
    return hit.element
}

func drawnSelection(_ view: LoomView, _ element: Element) throws -> NSRange? {
    guard let page = view.rustPage, page.isLive else { return try XCTUnwrap(element.renderObject as? TextLayer).selection?.range }
    guard page.selectionMark.superlayer != nil else { return nil }
    let selected = try XCTUnwrap(view.activeTextSelection)
    XCTAssertTrue(selected.element === element)
    let path = try XCTUnwrap(view.textBox(element)?.selectionPath(selected.range))
    XCTAssertEqual(page.selectionMark.path, path)
    return selected.range
}

func makeWindowedView(_ source: String) throws -> (LoomView, NSWindow) { try makeWindowedView(testView(source)) }

func makeWindowedView(_ view: LoomView) -> (LoomView, NSWindow) {
    let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    view.updateNow()
    return (view, window)
}
