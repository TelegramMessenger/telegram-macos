import AppKit
import LoomCore
import LoomUI
import SwiftSignalKit
import TGUIKit

enum VideoCropScene: LabScene {
    static let name = "videocrop"
    static let summary = "The video editor's crop box: TGUIKit SelectionRectView over the fitted still, hosted as EditVideoCropAreaView did (the area re-applies the aspect lock after every change), against media.video_crop.loom's CropBox (E-185, S-265). Drags drive both sides through mouse events, the legacy side through LabWindow's pointer"

    static var docFile: URL {
        let root = LabImages.repo
        return root.appendingPathComponent("packages/ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.video_crop.loom")
    }

    static let decls: String = {
        let source = (try? String(contentsOf: docFile, encoding: .utf8)) ?? ""
        guard let range = source.range(of: "\nVStack(") else { return "" }
        return source[..<range.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("meta ") }.joined(separator: "\n")
    }()

    static func still(_ size: NSSize) -> CGImage {
        generateImage(size, scale: 1.0, rotatedContext: { size, ctx in
            let colors = [NSColor(rgb: 0x1E3C72).cgColor, NSColor(rgb: 0x2A5298).cgColor, NSColor(rgb: 0xF3904F).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
                ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: size.height), options: [])
            }
            ctx.setFillColor(NSColor(rgb: 0xFFFFFF, alpha: 0.25).cgColor)
            ctx.fillEllipse(in: CGRect(x: 60, y: 60, width: 160, height: 160))
        })!
    }

    final class Images: LoomImageSource {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
        func handles(_ name: String) -> Bool { name.hasPrefix("videoCrop:still:") }
        func appliesTransforms(_ name: String) -> Bool { handles(name) }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            update(image, false)
            return nil
        }
    }

    static func dimensions(_ aspect: String) -> SelectionRectDimensions {
        switch aspect {
        case "original": return .original
        case "square": return .square
        case "2x3": return .x2_3
        case "3x5": return .x3_5
        case "3x4": return .x3_4
        case "4x5": return .x4_5
        case "5x7": return .x5_7
        case "9x16": return .x9_16
        case "16x9": return .x16_9
        default: return .none
        }
    }

    final class Legacy: View {
        let imageView = ImageView()
        let selection = SelectionRectView(frame: NSMakeRect(0, 0, 100, 100))
        let dimensions: SelectionRectDimensions
        private let rectDisposable = MetaDisposable()

        init(size: NSSize, image: CGImage, crop: CGRect?, aspect: String) {
            dimensions = VideoCropScene.dimensions(aspect)
            super.init(frame: NSRect(origin: .zero, size: size))
            backgroundColor = .black
            imageView.image = image
            addSubview(imageView)
            imageView.addSubview(selection)
            let fitted = NSMakeSize(CGFloat(image.width), CGFloat(image.height)).aspectFitted(size)
            imageView.frame = NSMakeRect(floor((size.width - fitted.width) / 2.0), floor((size.height - fitted.height) / 2.0), fitted.width, fitted.height)
            selection.frame = imageView.bounds
            rectDisposable.set(selection.updatedRect.start(next: { [weak self] rect in
                guard let self else { return }
                self.selection.applyRect(rect, force: true, dimensions: self.dimensions)
            }))
            let bounds = imageView.bounds
            let rect = crop.map { NSMakeRect($0.minX * bounds.width, $0.minY * bounds.height, $0.width * bounds.width, $0.height * bounds.height) } ?? bounds
            selection.applyRect(rect, force: true, dimensions: dimensions)
        }

        required init(frame frameRect: NSRect) {
            fatalError("init(frame:) has not been implemented")
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            rectDisposable.dispose()
        }

        func drag(from a: CGPoint, to b: CGPoint, clicks: Int = 1) {
            guard let window = window as? LabWindow else { return }
            func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                let location = selection.convert(p, to: nil)
                window.pointer = location
                return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
            }
            if let e = event(.leftMouseDown, a) { selection.mouseDown(with: e) }
            if a != b, let e = event(.leftMouseDragged, b) { selection.mouseDragged(with: e) }
            if let e = event(.leftMouseUp, b) { selection.mouseUp(with: e) }
            window.pointer = nil
        }
    }

    static func loomDrag(_ view: NSView, area: NSSize, still: NSSize, from a: CGPoint, to b: CGPoint, clicks: Int = 1) {
        guard let lv = view as? LoomView else { return }
        let fitted = still.aspectFitted(area)
        let origin = CGPoint(x: floor((area.width - fitted.width) / 2.0), y: floor((area.height - fitted.height) / 2.0))
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: lv.convert(CGPoint(x: origin.x + p.x, y: origin.y + p.y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: lv.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
        }
        if let e = event(.leftMouseDown, a) { lv.mouseDown(with: e) }
        if a != b, let e = event(.leftMouseDragged, b) { lv.mouseDragged(with: e) }
        if let e = event(.leftMouseUp, b) { lv.mouseUp(with: e) }
    }

    static func cropValue(_ crop: CGRect?) -> Value {
        guard let crop else { return .null }
        return .record(LoomRecord(["x": .double(Double(crop.minX)), "y": .double(Double(crop.minY)), "w": .double(Double(crop.width)), "h": .double(Double(crop.height))]))
    }

    static func variant(_ name: String, area: NSSize = NSMakeSize(704, 420), still stillSize: NSSize = NSMakeSize(640, 360), crop: CGRect? = nil, aspect: String = "none", drags: [(CGPoint, CGPoint, Int)] = [], perfStep: CGSize? = nil) -> LabVariant {
        let image = still(stillSize)
        let body = "ZStack { CropBox() }.frame(width: \(Int(area.width)), height: \(Int(area.height))).background(\"#000000\")"
        var v = LabVariant(name: name, size: area, legacy: { _ in
            Legacy(size: area, image: image, crop: crop, aspect: aspect)
        }, loom: body, decls: decls, state: [
            "width": .int(Int(area.width) + 48), "height": .int(Int(area.height) + 129),
            "stillWidth": .int(Int(stillSize.width)), "stillHeight": .int(Int(stillSize.height)),
            "selection": cropValue(crop), "aspect": .string(aspect),
        ])
        v.loomImages = Images(image)
        v.inputs = drags.map { a, b, clicks in
            .act(legacy: { root in
                var found: Legacy?
                func visit(_ view: NSView) {
                    if let legacy = view as? Legacy { found = legacy }
                    view.subviews.forEach(visit)
                }
                visit(root)
                found?.drag(from: a, to: b, clicks: clicks)
            }, loom: { view in
                loomDrag(view, area: area, still: stillSize, from: a, to: b, clicks: clicks)
            })
        }
        if let step = perfStep {
            let fitted = stillSize.aspectFitted(area)
            let r = crop.map { NSMakeRect($0.minX * fitted.width, $0.minY * fitted.height, $0.width * fitted.width, $0.height * fitted.height) } ?? NSRect(origin: .zero, size: fitted)
            let grab = CGPoint(x: r.midX, y: r.midY)
            v.perfLegacyUpdate = { view in
                (view as? Legacy)?.drag(from: grab, to: CGPoint(x: grab.x + step.width, y: grab.y + step.height))
            }
            v.perfLoomAction = { lv in
                _ = lv.runtime.handle("cropDrag", [.double(Double(step.width)), .double(Double(step.height)), .bool(false), .double(Double(grab.x)), .double(Double(grab.y))])
                _ = lv.runtime.handle("cropDrag", [.double(Double(step.width)), .double(Double(step.height)), .bool(true), .double(Double(grab.x)), .double(Double(grab.y))])
                lv.updateNow()
            }
        }
        return v
    }

    static func variants() -> [LabVariant] {
        let box = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        return [
            variant("whole"),
            variant("cropped", crop: CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.5)),
            variant("portrait", still: NSMakeSize(360, 640), crop: CGRect(x: 0.2, y: 0.1, width: 0.5, height: 0.7)),
            variant("square", aspect: "square"),
            variant("locked-9x16", still: NSMakeSize(360, 640), aspect: "16x9"),
            variant("minimum", crop: CGRect(x: 0, y: 0, width: 40.0 / 704.0, height: 40.0 / 396.0)),
            variant("moved", crop: box, drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 440.4, y: 251.3), 1)]),
            variant("moved-clamped", crop: box, drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 1000, y: -400), 1)]),
            variant("moved-halfpixel", area: NSMakeSize(700, 420), crop: box, drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 440.4, y: 251.3), 1)]),
            variant("resized-tl", crop: box, drags: [(CGPoint(x: 177, y: 100), CGPoint(x: 230.6, y: 140.2), 1)]),
            variant("resized-br", crop: box, drags: [(CGPoint(x: 522, y: 292), CGPoint(x: 600.2, y: 380.7), 1)]),
            variant("resized-minimum", crop: box, drags: [(CGPoint(x: 177, y: 100), CGPoint(x: 600, y: 380), 1)]),
            variant("resized-flip", crop: box, drags: [(CGPoint(x: 177, y: 100), CGPoint(x: 640, y: 120), 1)]),
            variant("locked-resized", crop: box, aspect: "square", drags: [(CGPoint(x: 522, y: 292), CGPoint(x: 470.5, y: 250.5), 1)]),
            variant("locked-moved", crop: box, aspect: "4x5", drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 120, y: 260), 1)]),
            variant("double-click", crop: box, drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 350, y: 200), 2)]),
            variant("double-click-locked", crop: box, aspect: "3x4", drags: [(CGPoint(x: 350, y: 200), CGPoint(x: 350, y: 200), 2)]),
            variant("perf-drag", crop: box, perfStep: CGSize(width: 7, height: 5)),
            variant("perf-drag-locked", crop: box, aspect: "square", perfStep: CGSize(width: 7, height: 5)),
        ]
    }
}
