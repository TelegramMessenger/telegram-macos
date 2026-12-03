import AppAnalytics
import Cocoa
import ColorPalette
import ImageCanvasUI
import ImageDecodeXPC
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramIconsTheme
import TelegramTheme
import TelegramUtils
import TGUIKit

private let editImageOverlayDot: CGImage = generateImage(NSMakeSize(12, 12), contextGenerator: { size, ctx in
    ctx.clear(size.bounds)
    ctx.setFillColor(.white)
    ctx.fillEllipse(in: size.bounds)
    ctx.setFillColor(dayClassicPalette.accent.cgColor)
    ctx.fillEllipse(in: size.bounds.insetBy(dx: 1, dy: 1))
})!

private func deg2rad(_ number: CGFloat) -> CGFloat {
    return number * .pi / 180
}

func transformPoints(points: [NSPoint], originalCanvasSize: NSSize, newCanvasSize: NSSize, angle: CGFloat, isHorizontalFlipped: Bool) -> [NSPoint] {
    let theta = deg2rad(angle)
    let originalCenterX = originalCanvasSize.width / 2
    let originalCenterY = originalCanvasSize.height / 2
    let newCenterX = newCanvasSize.width / 2
    let newCenterY = newCanvasSize.height / 2

    return points.map { point in
        var x = point.x
        var y = point.y

        if isHorizontalFlipped {
            x = originalCanvasSize.width - x
        }

        let tempX = x - originalCenterX
        let tempY = y - originalCenterY

        let rotatedX = tempX * cos(theta) - tempY * sin(theta)
        let rotatedY = tempX * sin(theta) + tempY * cos(theta)

        x = rotatedX + newCenterX
        y = rotatedY + newCenterY

        return NSMakePoint(x, y)
    }
}

private func rotatedCanvasSize(canvasSize: NSSize, angle: CGFloat) -> NSSize {
    let theta = deg2rad(angle)
    let width = canvasSize.width
    let height = canvasSize.height

    let newWidth = abs(width * cos(theta)) + abs(height * sin(theta))
    let newHeight = abs(width * sin(theta)) + abs(height * cos(theta))

    return NSSize(width: newWidth, height: newHeight)
}

private func paintingTransformAngle(_ data: EditedImageData, restore: Bool) -> CGFloat {
    var angle: CGFloat = 0
    if let orientation = data.orientation {
        switch orientation {
        case .up:
            angle = 0
        case .down:
            angle = restore ? -180 : 180
        case .left:
            if restore {
                angle = data.isHorizontalFlipped ? 270 : 90
            } else {
                angle = -90
            }
        case .right:
            if restore {
                angle = data.isHorizontalFlipped ? -270 : -90
            } else {
                angle = 90
            }
        default:
            break
        }
    }
    return angle
}

extension EditImageCanvasEntity {
    func transform(_ data: EditedImageData, restore: Bool = false) -> EditImageCanvasEntity {
        return self.transformed(angle: paintingTransformAngle(data, restore: restore), flipped: data.isHorizontalFlipped)
    }
}

extension EditImageDrawTouch {
    func transform(_ data: EditedImageData, restore: Bool = false) -> EditImageDrawTouch {
        var lines = self.lines
        var canvasSize = self.canvasSize

        let originalCanvasSize = canvasSize
        let angle = paintingTransformAngle(data, restore: restore)

        let flip = data.isHorizontalFlipped

        canvasSize = rotatedCanvasSize(canvasSize: originalCanvasSize, angle: angle)
        lines = transformPoints(points: lines, originalCanvasSize: originalCanvasSize, newCanvasSize: canvasSize, angle: angle, isHorizontalFlipped: flip)

        return .init(action: action, lines: lines, canvasSize: canvasSize, color: color, width: width)
    }
}

private func selectionDimensionKey(_ dimensions: SelectionRectDimensions) -> String {
    switch dimensions {
    case .none: return "none"
    case .original: return "original"
    case .square: return "square"
    case .x2_3: return "2x3"
    case .x3_5: return "3x5"
    case .x3_4: return "3x4"
    case .x4_5: return "4x5"
    case .x5_7: return "5x7"
    case .x9_16: return "9x16"
    case .x16_9: return "16x9"
    }
}

private func selectionDimensionValue(_ key: String) -> SelectionRectDimensions {
    switch key {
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

private final class EditImageOverlayItemView: Control {
    private enum ResizeDirection {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
        case middleTop
        case middleBottom
        case middleLeft
        case middleRight
    }

    private struct InitialResize {
        var startRect: NSRect
        var direction: ResizeDirection
        var startPoint: NSPoint

        func makeRect(_ point: NSPoint, aspect: Bool) -> NSRect {
            var rect = self.startRect
            let aspectRatio = rect.width / rect.height
            let current = startPoint - point

            switch direction {
            case .topLeft:
                if aspect {
                    rect.size.width -= max(-current.x, current.y)
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.width += current.x
                    rect.size.height -= current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX + size.width, rect.minY + size.height)
            case .topRight:
                if aspect {
                    rect.size.width -= min(current.x, current.y)
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.width -= current.x
                    rect.size.height -= current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX, rect.minY + size.height)
            case .bottomRight:
                if aspect {
                    rect.size.width += min(-current.x, current.y)
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.width -= current.x
                    rect.size.height += current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
            case .bottomLeft:
                if aspect {
                    rect.size.width += min(current.x, current.y)
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.width += current.x
                    rect.size.height += current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX + size.width, rect.minY)
            case .middleBottom:
                if aspect {
                    rect.size.width += current.y * aspectRatio
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.height += current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX + size.width / 2, rect.minY)
            case .middleTop:
                if aspect {
                    rect.size.width -= current.y * aspectRatio
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.height -= current.y
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX + size.width / 2, rect.minY + size.height)
            case .middleLeft:
                rect.size.width += current.x
                if aspect {
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.height -= current.x * aspectRatio
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX + size.width, rect.minY + size.height / 2)
            case .middleRight:
                rect.size.width -= current.x
                if aspect {
                    rect.size.height = rect.size.width / aspectRatio
                } else {
                    rect.size.height += current.x * aspectRatio
                }
                rect.size.width = max(0, rect.size.width)
                rect.size.height = max(0, rect.size.height)
                let size = self.startRect.size - rect.size
                rect.origin = NSMakePoint(rect.minX, rect.minY + size.height / 2)
            }
            return rect
        }
    }

    private let topLeft = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let topRight = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let bottomRight = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let bottomLeft = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let bottomMiddle = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let topMiddle = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let leftMiddle = ImageButton(frame: NSMakeRect(0, 0, 12, 12))
    private let rightMiddle = ImageButton(frame: NSMakeRect(0, 0, 12, 12))

    private let controls = View()
    private let mover = Control()
    private let imageView = ImageView()

    private(set) var image: EditedImageData.Image
    private let update: (NSRect, Bool) -> Void
    private var start: NSPoint?
    private var resizer: InitialResize?

    init(_ image: EditedImageData.Image, update: @escaping (NSRect, Bool) -> Void, bringToFront: @escaping () -> Void, select: @escaping () -> Void) {
        self.image = image
        self.update = update
        super.init(frame: image.rect.insetBy(dx: -13, dy: -13))
        imageView.frame = image.rect.size.bounds
        imageView.isAccessibilityDecorative = true
        addSubview(imageView)
        addSubview(controls)

        let resizeLabel = L.voiceOver.commonResize
        let handles: [(ImageButton, ResizeDirection, NSCursor?)] = [
            (topLeft, .topLeft, NSCursor.set_windowResizeNorthWestSouthEastCursor),
            (topRight, .topRight, NSCursor.set_windowResizeNorthEastSouthWestCursor),
            (bottomRight, .bottomRight, NSCursor.set_windowResizeNorthWestSouthEastCursor),
            (bottomLeft, .bottomLeft, NSCursor.set_windowResizeNorthEastSouthWestCursor),
            (bottomMiddle, .middleBottom, NSCursor.resizeUpDown),
            (topMiddle, .middleTop, NSCursor.resizeUpDown),
            (leftMiddle, .middleLeft, NSCursor.resizeLeftRight),
            (rightMiddle, .middleRight, NSCursor.resizeLeftRight),
        ]

        mover.setAccessibilityLabel(L.voiceOver.commonPhoto)
        mover.set(cursor: NSCursor.pointingHand, for: .Hover)
        mover.set(cursor: NSCursor.pointingHand, for: .Highlight)

        for (handle, direction, cursor) in handles {
            handle.setAccessibilityLabel(resizeLabel)
            handle.scaleOnClick = true
            handle.autohighlight = false
            handle.set(image: editImageOverlayDot, for: .Normal)
            if let cursor {
                handle.set(cursor: cursor, for: .Hover)
                handle.set(cursor: cursor, for: .Highlight)
            }
            handle.set(handler: { [weak self] _ in
                self?.initResizer(direction)
            }, for: .Down)
            handle.set(handler: { [weak self] _ in
                self?.resize(direction)
            }, for: .MouseDragging)
            handle.set(handler: { [weak self] _ in
                self?.resize(direction, finish: true)
            }, for: .Up)
            controls.addSubview(handle)
        }

        addSubview(mover)

        mover.set(handler: { _ in
            if let event = Control.currentInteractionEvent {
                if event.clickCount == 1 {
                    select()
                } else if event.clickCount == 2 {
                    bringToFront()
                }
            }
        }, for: .Click)

        mover.set(handler: { [weak self] _ in
            guard let strongSelf = self, let window = strongSelf.window else { return }
            strongSelf.start = window.mouseLocationOutsideOfEventStream
            update(strongSelf.image.rect, true)
        }, for: .Down)

        mover.set(handler: { [weak self] _ in
            guard let strongSelf = self, let window = strongSelf.window, let start = strongSelf.start else { return }
            let current = window.mouseLocationOutsideOfEventStream
            let result = NSMakePoint(current.x - start.x, start.y - current.y)
            update(strongSelf.image.rect.offsetBy(dx: result.x, dy: result.y), false)
            strongSelf.start = current
        }, for: .MouseDragging)

        mover.set(handler: { [weak self] _ in
            guard let strongSelf = self else { return }
            update(strongSelf.image.rect, false)
            strongSelf.start = nil
        }, for: .Up)

        imageView.contentGravity = .resize
        imageView.image = image.img._cgImage
        needsLayout = true
    }

    private func initResizer(_ direction: ResizeDirection) {
        guard let window = self.window else { return }
        self.resizer = .init(startRect: self.image.rect, direction: direction, startPoint: window.mouseLocationOutsideOfEventStream)
        self.update(self.image.rect, true)
    }

    private func resize(_ direction: ResizeDirection, finish: Bool = false) {
        guard let window = self.window, let resizer = self.resizer, let event = Control.currentInteractionEvent else { return }
        let rect = resizer.makeRect(window.mouseLocationOutsideOfEventStream, aspect: !event.modifierFlags.contains(.shift))
        self.update(rect, false)
        if finish {
            self.resizer = nil
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    func update(with image: EditedImageData.Image, isSelected: Bool) {
        self.image = image
        controls.isHidden = !isSelected
        frame = image.rect.insetBy(dx: -13, dy: -13)
        self.imageView.frame = image.rect
        needsLayout = true
    }

    override func layout() {
        super.layout()
        imageView.frame = focus(image.rect.size)
        controls.frame = bounds
        mover.frame = imageView.frame

        topLeft.setFrameOrigin(NSMakePoint(0, 0))
        topRight.setFrameOrigin(NSMakePoint(controls.frame.width - topRight.frame.width, 0))
        bottomRight.setFrameOrigin(NSMakePoint(controls.frame.width - topRight.frame.width, controls.frame.height - topRight.frame.height))
        bottomLeft.setFrameOrigin(NSMakePoint(0, controls.frame.height - topRight.frame.height))
        topMiddle.centerX(y: 0)
        bottomMiddle.centerX(y: controls.frame.height - topRight.frame.height)
        leftMiddle.centerY(x: 0)
        rightMiddle.centerY(x: controls.frame.width - topRight.frame.width)
    }
}

private final class EditImageCanvasView: View {
    private let imagesView = View()
    private var images: [AnyHashable: EditImageOverlayItemView] = [:]

    let imageView = ImageView()
    private let sourceImage: CGImage
    let selectionRectView = SelectionRectView(frame: NSMakeRect(0, 0, 100, 100))
    private let imageContainer = View()
    private var currentData: EditedImageData?
    private let fakeCorners: (topLeft: ImageView, topRight: ImageView, bottomLeft: ImageView, bottomRight: ImageView)
    private let updatedRectDisposable = MetaDisposable()
    private var elementsHidden = false

    var updateImage: ((AnyHashable, NSRect, Bool) -> Void)?
    var bringImageToFront: ((AnyHashable) -> Void)?
    var selectImage: ((AnyHashable) -> Void)?
    var onUpdatedRect: ((NSRect) -> Void)?
    var onBackdropTap: (() -> Void)?
    var onFirstLayout: ((NSSize) -> Void)?
    var onWindowChanged: ((Window?, LoomView?) -> Void)?

    required init(frame frameRect: NSRect, image: CGImage) {
        self.sourceImage = image
        let corners = generateSelectionAreaCorners(.white)
        fakeCorners = (topLeft: ImageView(), topRight: ImageView(), bottomLeft: ImageView(), bottomRight: ImageView())
        fakeCorners.topLeft.image = corners.topLeft
        fakeCorners.topRight.image = corners.topRight
        fakeCorners.bottomLeft.image = corners.bottomLeft
        fakeCorners.bottomRight.image = corners.bottomRight
        fakeCorners.topLeft.sizeToFit()
        fakeCorners.topRight.sizeToFit()
        fakeCorners.bottomLeft.sizeToFit()
        fakeCorners.bottomRight.sizeToFit()

        imageView.background = .white
        super.init(frame: frameRect)
        backgroundColor = .clear

        imageContainer.addSubview(fakeCorners.topLeft)
        imageContainer.addSubview(fakeCorners.topRight)
        imageContainer.addSubview(fakeCorners.bottomLeft)
        imageContainer.addSubview(fakeCorners.bottomRight)

        imageView.wantsLayer = true
        imageView.image = image
        imageView.setAccessibilityLabel(L.voiceOver.commonPhoto)
        addSubview(imageContainer)
        imageContainer.addSubview(imageView)
        imageView.addSubview(selectionRectView)
        imageContainer.addSubview(imagesView)
        autoresizesSubviews = false

        updatedRectDisposable.set(selectionRectView.updatedRect.start(next: { [weak self] rect in
            self?.onUpdatedRect?(rect)
            self?.needsLayout = true
        }))
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    deinit {
        updatedRectDisposable.dispose()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?(window as? Window, enclosingLoomView())
    }

    private func enclosingLoomView() -> LoomView? {
        var current: NSView? = superview
        while let view = current {
            if let loom = view as? LoomView {
                return loom
            }
            current = view.superview
        }
        return nil
    }

    var selectedRect: NSRect {
        guard let rendered = imageView.image, selectionRectView.frame.width > 0, selectionRectView.frame.height > 0 else {
            return .zero
        }
        let multiplierX = rendered.size.width / selectionRectView.frame.width
        let multiplierY = rendered.size.height / selectionRectView.frame.height
        let rect = NSMakeRect(selectionRectView.selectedRect.minX, selectionRectView.selectedRect.minY, selectionRectView.selectedRect.width, selectionRectView.selectedRect.height)
        return rect.apply(multiplier: NSMakeSize(multiplierX, multiplierY))
    }

    var selectedImageSize: NSSize {
        return imageView.image?.size ?? sourceImage.size
    }

    func applyEditedData(_ value: EditedImageData, elementsHidden: Bool, forceSelectionDimensions: Bool = false) {
        if value.isNeedToRegenerate(currentData) {
            imageView.image = value.makeImage(sourceImage, interface: true)
        }
        currentData = value
        self.elementsHidden = elementsHidden
        imageContainer.isHidden = elementsHidden

        layoutImageFrame(oldSize: frame.size, newSize: frame.size)

        if imageView.frame.width > 0 && imageView.frame.height > 0 {
            applySelectionRect(value, force: forceSelectionDimensions)
        }

        updateImages(value.images, state: value)
        needsLayout = true
    }

    func applySelectionRect(_ value: EditedImageData, force: Bool) {
        guard imageView.frame.width > 0 && imageView.frame.height > 0 else { return }
        if value.selectedRect != NSZeroRect {
            selectionRectView.applyRect(value.selectedRect, force: force || selectionRectView.dimensions != value.dimensions, dimensions: value.dimensions)
        } else {
            selectionRectView.applyRect(imageView.bounds, force: force, dimensions: value.dimensions)
        }
        updateFakeCorners()
        needsLayout = true
    }

    func hideElements(_ hide: Bool) {
        elementsHidden = hide
        imageContainer.isHidden = hide
    }

    private func updateImages(_ items: [EditedImageData.Image], state: EditedImageData) {
        var validIds: Set<AnyHashable> = Set()

        for item in items {
            validIds.insert(item.stableId)
            let view: EditImageOverlayItemView
            if let current = images[item.stableId] {
                view = current
            } else {
                view = EditImageOverlayItemView(item, update: { [weak self] rect, start in
                    self?.updateImage?(item.stableId, rect, start)
                }, bringToFront: { [weak self] in
                    self?.bringImageToFront?(item.stableId)
                }, select: { [weak self] in
                    self?.selectImage?(item.stableId)
                })
                images[item.stableId] = view
                imagesView.addSubview(view)
            }
            view.update(with: item, isSelected: state.selectedImage == item.stableId)
        }

        var removeKeys: [AnyHashable] = []
        for (key, itemView) in images where !validIds.contains(key) {
            removeKeys.append(key)
            itemView.removeFromSuperview()
        }
        for key in removeKeys {
            images.removeValue(forKey: key)
        }

        imagesView.subviews = imagesView.subviews.sorted(by: { lhs, rhs in
            guard let lhs = lhs as? EditImageOverlayItemView,
                  let rhs = rhs as? EditImageOverlayItemView,
                  let leftIndex = items.firstIndex(of: lhs.image),
                  let rightIndex = items.firstIndex(of: rhs.image) else {
                return false
            }
            return leftIndex < rightIndex
        })
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if !elementsHidden && !imageView._mouseInside() && !selectionRectView.inDragging {
            onBackdropTap?()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldSize = self.frame.size
        super.setFrameSize(newSize)
        layoutImageFrame(oldSize: oldSize, newSize: newSize)
    }

    private func layoutImageFrame(oldSize: NSSize, newSize: NSSize) {
        guard newSize.width > 8, newSize.height > 8, let rendered = imageView.image else { return }
        imageContainer.frame = bounds
        let imageSize = rendered.size.fitted(NSMakeSize(imageContainer.frame.width - 8, imageContainer.frame.height - 8))
        let oldImageSize = imageView.frame.size
        imageView.setFrameSize(imageSize)
        selectionRectView.frame = imageView.bounds
        imageView.center()
        imagesView.frame = imageView.frame

        if oldSize != newSize, oldSize != NSZeroSize, oldImageSize.width > 0, oldImageSize.height > 0, selectionRectView.selectedRect != NSZeroRect {
            let multiplier = NSMakeSize(imageSize.width / oldImageSize.width, imageSize.height / oldImageSize.height)
            selectionRectView.applyRect(selectionRectView.selectedRect.apply(multiplier: multiplier), dimensions: selectionRectView.dimensions)
        }

        if imageSize.width > 0 && imageSize.height > 0 {
            onFirstLayout?(imageSize)
        }
        updateFakeCorners()
    }

    private func updateFakeCorners() {
        fakeCorners.topLeft.setFrameOrigin(selectionRectView.convert(selectionRectView.topLeftPosition, to: fakeCorners.topLeft.superview))
        fakeCorners.topRight.setFrameOrigin(selectionRectView.convert(selectionRectView.topRightPosition, to: fakeCorners.topRight.superview))
        fakeCorners.bottomLeft.setFrameOrigin(selectionRectView.convert(selectionRectView.bottomLeftPosition, to: fakeCorners.bottomLeft.superview))
        fakeCorners.bottomRight.setFrameOrigin(selectionRectView.convert(selectionRectView.bottomRightPosition, to: fakeCorners.bottomRight.superview))
    }

    override func layout() {
        super.layout()
        updateFakeCorners()
    }
}

private final class EditImageCanvasControl: LoomNativeControl {
    let canvasView: EditImageCanvasView
    var view: NSView { canvasView }

    init(session: EditImageSession) {
        self.canvasView = EditImageCanvasView(frame: .zero, image: session.image)
        session.attachCanvas(canvasView)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        canvasView.hideElements(element.style.hidden)
    }
}

private final class EditImageImageSource: LoomImageSource {
    private var cache: [String: CGImage] = [:]
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("editImage:") || (fallback?.handles(name) ?? false)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (_ image: CGImage?, _ animated: Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("editImage:") else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        if let cached = cache[name] {
            update(cached, false)
            return nil
        }
        let image = render(name: name)
        if let image {
            cache[name] = image
        }
        update(image, false)
        return nil
    }

    private func render(name: String) -> CGImage? {
        let parts = name.split(separator: ":")
        guard parts.count == 3, parts[0] == "editImage" else { return nil }
        let color: NSColor = parts[2] == "hover" ? .white : NSColor.white.withAlphaComponent(0.8)
        return editImageToolIcon(String(parts[1]))?.precomposed(color)
    }
}

private final class EditImageSession {
    let path: URL
    let context: any AccountContextProtocol
    let image: CGImage
    let settings: EditControllerSettings
    let doneString: String?
    let confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?
    let canCutOut: Bool
    let allowsAnimation: Bool
    let initialAnalyticsContext: AnalyticsContext?
    let fixedModalSize: NSSize?

    let editState: Atomic<EditedImageData>
    let exportDisposable = MetaDisposable()
    let pasteDisposable = MetaDisposable()

    var isExporting = false
    var exportGeneration: UInt64 = 0
    var markAsClosed = false
    var hasClosed = false
    var elementsHidden = false
    private var didApplyInitialSettings = false
    private var didDeliverResult = false
    private var pendingResult: (URL, EditedImageData?)?
    private var onResultCallback: (URL, EditedImageData?) -> Void
    private var onCancelledCallback: (() -> Void)?
    private var onCloseCallback: () -> Void

    private var stateListener: ((Value) -> Void)?
    private weak var hostModal: LoomModalController?
    private weak var hostScreen: LoomScreenController?
    private weak var loomView: LoomView?
    private weak var canvasView: EditImageCanvasView?
    private weak var registeredWindow: Window?
    private let keyHandlerToken = NSObject()
    private var previousCopyHandler: (() -> Void)?
    private var previousPasteHandler: (() -> Bool)?
    private var resizeObserver: NSObjectProtocol?

    init(
        path: URL,
        context: any AccountContextProtocol,
        defaultData: EditedImageData?,
        settings: EditControllerSettings,
        doneString: String?,
        confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?,
        canCutOut: Bool,
        allowsAnimation: Bool,
        decodedImage: CGImage,
        analyticsContext: AnalyticsContext?,
        fixedModalSize: NSSize?,
        onResult: @escaping (URL, EditedImageData?) -> Void,
        onCancelled: (() -> Void)?,
        onClose: @escaping () -> Void
    ) {
        self.path = path
        self.context = context
        self.image = decodedImage
        self.settings = settings
        self.doneString = doneString
        self.confirm = confirm
        self.canCutOut = canCutOut
        self.allowsAnimation = allowsAnimation
        self.initialAnalyticsContext = analyticsContext
        self.fixedModalSize = fixedModalSize
        self.onResultCallback = onResult
        self.onCancelledCallback = onCancelled
        self.onCloseCallback = onClose

        let initial = EditedImageData(originalUrl: path, selectedRect: .zero, dimensions: .none, isHorizontalFlipped: false, paintings: [], images: [])
        self.editState = Atomic(value: defaultData ?? initial)
    }

    deinit {
        removeWindowHandlers()
        exportDisposable.dispose()
        pasteDisposable.dispose()
    }

    var effectiveAnalyticsContext: AnalyticsContext {
        hostModal?.analyticsContext ?? hostScreen?.analyticsContext ?? initialAnalyticsContext ?? Analytics.shared.unresolvedContext()
    }

    var effectiveWindow: Window? {
        hostModal?.window ?? registeredWindow ?? context.window
    }

    var supportsCutout: Bool {
        if #available(macOS 14.0, *), canCutOut {
            return true
        }
        return false
    }

    var sizesDisabled: Bool {
        if case .disableSizes = settings {
            return true
        }
        return false
    }

    func attach(modal: LoomModalController, screen: LoomScreenController) {
        self.hostModal = modal
        self.hostScreen = screen
    }

    func attachLoomView(_ view: LoomView) {
        self.loomView = view
        if let window = view.window as? Window {
            installWindowHandlers(on: window)
        }
    }

    func attachCanvas(_ view: EditImageCanvasView) {
        self.canvasView = view
        view.updateImage = { [weak self] stableId, rect, start in
            self?.updateValue { current in
                var current = current
                if let index = current.images.firstIndex(where: { $0.stableId == stableId }) {
                    if start {
                        current.undo.append(.images(current.images, current.selectedImage))
                    }
                    current.images[index].rect = rect
                    current.selectedImage = stableId
                }
                return current
            }
        }
        view.bringImageToFront = { [weak self] stableId in
            self?.updateValue { current in
                var current = current
                if let index = current.images.firstIndex(where: { $0.stableId == stableId }) {
                    if index != current.images.count - 1 {
                        current.undo.append(.images(current.images, current.selectedImage))
                        current.images.move(at: index, to: current.images.count - 1)
                        current.selectedImage = stableId
                    }
                }
                return current
            }
        }
        view.selectImage = { [weak self] stableId in
            self?.updateValue { current in
                var current = current
                current.selectedImage = stableId
                return current
            }
        }
        view.onUpdatedRect = { [weak self] rect in
            self?.updateValue(applyToCanvas: false) { current in
                var current = current
                current.selectedRect = rect
                return current
            }
        }
        view.onBackdropTap = { [weak self] in
            self?.loomView?.handle("backdropCancel")
        }
        view.onFirstLayout = { [weak self] imageSize in
            self?.applyInitialSettingsIfNeeded(imageSize: imageSize)
        }
        view.onWindowChanged = { [weak self] window, loomView in
            guard let self else { return }
            if let loomView {
                self.loomView = loomView
            }
            if let window {
                self.installWindowHandlers(on: window)
            } else {
                self.removeWindowHandlers()
            }
        }
        if case let .disableSizes(_, circle) = settings {
            view.selectionRectView.isCircleCap = circle
        } else {
            view.selectionRectView.isCircleCap = false
        }
        view.applyEditedData(editState.with { $0 }, elementsHidden: elementsHidden)
    }

    private func applyInitialSettingsIfNeeded(imageSize: NSSize) {
        guard !didApplyInitialSettings else { return }
        didApplyInitialSettings = true
        switch settings {
        case let .disableSizes(dimensions, circle):
            let size = NSMakeSize(200, 200).aspectFitted(imageSize)
            let rect = NSMakeRect((imageSize.width - size.width) / 2, (imageSize.height - size.height) / 2, size.width, size.height)
            canvasView?.selectionRectView.isCircleCap = circle
            updateValue(forceSelectionDimensions: true) { current in
                var current = current
                current.dimensions = dimensions
                current.selectedRect = rect
                return current
            }
        case .plain:
            canvasView?.selectionRectView.isCircleCap = false
            canvasView?.applySelectionRect(editState.with { $0 }, force: false)
        }
    }

    func subscribeState(_ update: @escaping (Value) -> Void) -> () -> Void {
        stateListener = update
        publishState()
        return { [weak self] in
            self?.stateListener = nil
        }
    }

    private func publishState() {
        var data = editState.with { $0 }
        if !didApplyInitialSettings, case let .disableSizes(dimensions, _) = settings {
            data.dimensions = dimensions
        }
        stateListener?(Self.stateValue(
            data: data,
            elementsHidden: elementsHidden,
            sizesDisabled: sizesDisabled,
            canCutOut: supportsCutout,
            doneString: doneString ?? "",
            isExporting: isExporting
        ))
    }

    static func stateValue(
        data: EditedImageData,
        elementsHidden: Bool,
        sizesDisabled: Bool,
        canCutOut: Bool,
        doneString: String,
        isExporting: Bool
    ) -> Value {
        .record([
            "ready": .bool(true),
            "canReset": .bool(true),
            "elementsHidden": .bool(elementsHidden),
            "isRotated": .bool(data.orientation != nil),
            "isHorizontalFlipped": .bool(data.isHorizontalFlipped),
            "hasDrawings": .bool(!data.paintings.isEmpty || !data.entities.isEmpty),
            "hasDimensions": .bool(data.dimensions != .none),
            "dimensions": .string(selectionDimensionKey(data.dimensions)),
            "sizesDisabled": .bool(sizesDisabled),
            "canCutOut": .bool(canCutOut),
            "doneString": .string(doneString),
            "isExporting": .bool(isExporting),
            "hasSelectedImage": .bool(data.selectedImage != nil),
            "canUndo": .bool(!data.undo.isEmpty),
            "canRedo": .bool(!data.redo.isEmpty),
        ])
    }

    private func updateValue(applyToCanvas: Bool = true, forceSelectionDimensions: Bool = false, _ f: @escaping (EditedImageData) -> EditedImageData) {
        let updated = editState.modify(f)
        if applyToCanvas {
            canvasView?.applyEditedData(updated, elementsHidden: elementsHidden, forceSelectionDimensions: forceSelectionDimensions)
        }
        publishState()
    }

    private func setElementsHidden(_ hidden: Bool) {
        elementsHidden = hidden
        canvasView?.hideElements(hidden)
        publishState()
    }

    func rotate() {
        var rect = NSZeroRect
        let imageSize = canvasView?.imageView.frame.size ?? .zero
        updateValue { current in
            var current = current
            rect = current.selectedRect
            let orientation: ImageOrientation?
            if let value = current.orientation {
                switch value {
                case .right:
                    orientation = .down
                case .down:
                    orientation = .left
                default:
                    orientation = nil
                }
            } else {
                orientation = .right
            }
            current.orientation = orientation
            return current
        }

        let newSize = canvasView?.imageView.frame.size ?? .zero
        guard imageSize.width > 0, imageSize.height > 0, newSize.width > 0, newSize.height > 0 else { return }
        let multiplierWidth = newSize.height / imageSize.width
        let multiplierHeight = newSize.width / imageSize.height

        rect = rect.rotate90Degress(parentSize: imageSize)
        rect = rect.apply(multiplier: NSMakeSize(multiplierHeight, multiplierWidth))

        updateValue { current in
            var current = current
            current.selectedRect = rect
            return current
        }
    }

    func flip() {
        let imageSize = canvasView?.imageView.frame.size ?? .zero
        updateValue { current in
            var current = current
            var rect = current.selectedRect
            if imageSize.width > 0 {
                rect.origin.x = imageSize.width - rect.maxX
            }
            current.isHorizontalFlipped = !current.isHorizontalFlipped
            current.selectedRect = rect
            return current
        }
    }

    func setDimensions(_ key: String) {
        guard !sizesDisabled else { return }
        let dimension = selectionDimensionValue(key)
        updateValue { current in
            var current = current
            current.dimensions = dimension
            return current
        }
    }

    func reset() {
        updateValue { current in
            var current = current
            current.selectedRect = .zero
            current.isHorizontalFlipped = false
            current.dimensions = .none
            current.orientation = nil
            current.paintings = []
            current.entities = []
            current.images = []
            current.selectedImage = nil
            return current
        }
    }

    func openDraw() {
        guard let window = effectiveWindow, !markAsClosed else { return }
        setElementsHidden(true)
        let analyticsContext = effectiveAnalyticsContext
        let data = editState.with { $0 }
        let image = data.makeImage(self.image, interface: true, applyPainting: false)

        let paintings = data.paintings.map {
            $0.transform(data, restore: true)
        }
        let entities = data.entities.map {
            $0.transform(data, restore: true)
        }

        guard let editor = EditImageCanvasController(image: image, actions: paintings, entities: entities, context: context, updatedImage: { [weak self] paintings, entities in
            guard let self else { return }
            let paintings = paintings.map {
                $0.transform(data)
            }
            let entities = entities.map {
                $0.transform(data)
            }
            self.updateValue { current in
                var current = current
                current.paintings = paintings
                current.entities = entities
                return current
            }
        }, closeHandler: { [weak self] in
            self?.setElementsHidden(false)
        }, options: EditImageCanvasOptions(analyticsContext: analyticsContext)) else {
            setElementsHidden(false)
            return
        }
        showModal(with: editor, for: window, animated: false, animationType: .alpha)
    }

    func openCutout(event: String, call: LoomCall) {
        guard #available(macOS 14.0, *), canCutOut, let window = effectiveWindow, let canvasView, !markAsClosed else { return }
        let data = editState.with { $0 }
        guard let cropped = data.makeImage(self.image, interface: false).cropping(to: canvasView.selectedRect) else { return }
        setElementsHidden(true)
        guard let editor = EditImageCutoutLoomController(context: context, window: window, image: cropped, completion: { [weak self] url, _ in
            self?.applyCutout(url, event: event, call: call)
        }, closeHandler: { [weak self] in
            guard let self, !self.markAsClosed else { return }
            self.setElementsHidden(false)
        }) else {
            setElementsHidden(false)
            return
        }
        editor.screen.analyticsContext = effectiveAnalyticsContext
        showModal(with: editor, for: window, animated: false, animationType: .alpha)
    }

    private func applyCutout(_ url: URL, event: String, call: LoomCall) {
        guard !markAsClosed else { return }
        markAsClosed = true
        onCancelledCallback = nil
        pendingResult = (url, nil)
        guard !hasClosed else { return }
        call.send(event, [])
    }

    func save(event: String, call: LoomCall) {
        guard !markAsClosed, !isExporting else { return }
        isExporting = true
        publishState()
        exportGeneration &+= 1
        let generation = exportGeneration
        let currentData = self.editState.modify { $0 }
        let selectedRect = canvasView?.selectedRect ?? CGRect(origin: .zero, size: image.size)
        let selectedImageSize = canvasView?.selectedImageSize ?? image.size
        let dataSignal = EditedImageData.generateNewUrl(data: currentData, selectedRect: selectedRect, selectedImageSize: selectedImageSize, allowsAnimation: allowsAnimation) |> take(1) |> deliverOnMainQueue
        exportDisposable.set(dataSignal.start(next: { [weak self] result in
            guard let self, !self.markAsClosed, self.exportGeneration == generation else { return }
            self.isExporting = false
            self.publishState()
            guard case let .success(url) = result, self.editState.with({ $0 == currentData }) else {
                call.send(event, [.string("saveFailed")])
                return
            }
            let invoke = { [weak self] in
                guard let self, !self.markAsClosed, self.exportGeneration == generation else { return }
                guard self.editState.with({ $0 == currentData }) else {
                    call.send(event, [.string("editsChanged")])
                    return
                }
                self.markAsClosed = true
                self.onCancelledCallback = nil
                self.pendingResult = (url, url == currentData.originalUrl ? nil : currentData)
                call.send(event, [.string("saved")])
            }
            if let confirm = self.confirm {
                confirm(.single(url), invoke)
            } else {
                invoke()
            }
        }))
    }

    func cancel() {
        guard !hasClosed else { return }
        let analyticsPresentation = effectiveAnalyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        let onCancelled = !markAsClosed ? onCancelledCallback : nil
        onCancelledCallback = nil
        markAsClosed = true
        onCancelled?()
    }

    func deleteSelectedImage() {
        updateValue { current in
            var current = current
            if let selected = current.selectedImage {
                if let index = current.images.firstIndex(where: { $0.stableId == selected }) {
                    current.undo.append(.images(current.images, current.selectedImage))
                    current.images.remove(at: index)
                }
                current.selectedImage = current.images.last?.stableId
            }
            return current
        }
    }

    func undo() {
        updateValue { current in
            var current = current
            if !current.undo.isEmpty {
                let action = current.undo.removeLast()
                switch action {
                case let .images(images, selected):
                    current.redo.append(.images(current.images, current.selectedImage))
                    current.images = images
                    current.selectedImage = selected
                }
            }
            return current
        }
    }

    func redo() {
        updateValue { current in
            var current = current
            if !current.redo.isEmpty {
                let action = current.redo.removeLast()
                switch action {
                case let .images(images, selected):
                    current.undo.append(.images(current.images, current.selectedImage))
                    current.images = images
                    current.selectedImage = selected
                }
            }
            return current
        }
    }

    func copySomething() {
        let selected: EditedImageData.Image? = editState.with { current in
            if let selectedId = current.selectedImage,
               let index = current.images.firstIndex(where: { $0.stableId == selectedId }) {
                return current.images[index]
            }
            return nil
        }
        if let selected {
            copyToClipboard(selected.url, selected.img)
        }
    }

    private func paste() {
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        subscription.set((AppActions.perform(.avatarEditorPasteboardUrls, context, NSPasteboard.general) ?? .single([])).start(next: { [weak self] urls in
            self?.processPasteUrls(urls)
        }))
    }

    private func processPasteUrls(_ urls: [URL]) {
        let decode = Signal<[(URL, NSImage)], NoError> { subscriber in
            let images = urls.compactMap { url -> (URL, NSImage)? in
                guard let data = isolatedImageData(contentsOf: url),
                      let image = isolatedImportCGImage(data: data, maxPixelSize: ImageDecodeLimits.maximumSide, preservingSourceColorSpace: true) else { return nil }
                return (url, NSImage(cgImage: image, size: image.size))
            }
            subscriber.putNext(images)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue
        pasteDisposable.set(decode.start(next: { [weak self] decoded in
            guard let self, !self.hasClosed else { return }
            self.addPastedImages(decoded)
        }))
    }

    private func addPastedImages(_ decoded: [(URL, NSImage)]) {
        guard let canvasView, let rendered = canvasView.imageView.image, canvasView.imageView.frame.width > 0, canvasView.imageView.frame.height > 0 else { return }
        var items: [EditedImageData.Image] = []
        for (url, image) in decoded {
            let fitSize = NSMakeSize(max(min(canvasView.imageView.frame.width / 2, image.size.width), 50), max(min(canvasView.imageView.frame.height / 2, image.size.height), 50))
            let size = image.size.aspectFitted(fitSize)
            var rect = canvasView.imageView.focus(size)
            let deltaY = floor(rect.origin.y * 0.1)
            if deltaY > 0 {
                rect.origin.y = CGFloat.random(in: max(0, rect.origin.y - deltaY) ..< rect.origin.y + deltaY)
            }
            let deltaX = floor(rect.origin.x * 0.1)
            if deltaX > 0 {
                rect.origin.x = CGFloat.random(in: max(0, rect.origin.x - deltaX) ..< rect.origin.x + deltaX)
            }

            let multiplierW = rendered.size.width / canvasView.imageView.frame.width
            let multiplierH = rendered.size.height / canvasView.imageView.frame.height

            items.append(.init(url: url, img: image, stableId: arc4random64(), rect: rect, multiplier: NSMakeSize(multiplierW, multiplierH), rotation: 0))
        }
        updateValue { current in
            var current = current
            current.undo.append(.images(current.images, current.selectedImage))
            current.images.append(contentsOf: items)
            if !items.isEmpty {
                current.selectedImage = items.last?.stableId
            }
            return current
        }
    }

    func triggerPaste() {
        paste()
    }

    func handleResult(_ value: Value) {
        deliverPendingResult()
    }

    private func deliverPendingResult() {
        guard !didDeliverResult, let result = pendingResult else { return }
        didDeliverResult = true
        pendingResult = nil
        onResultCallback(result.0, result.1)
    }

    func handleClose() {
        guard !hasClosed else { return }
        let analyticsPresentation = effectiveAnalyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        hasClosed = true
        markAsClosed = true
        deliverPendingResult()
        exportDisposable.set(nil)
        pasteDisposable.set(nil)
        removeWindowHandlers()
        onCancelledCallback = nil
        let onClose = onCloseCallback
        onCloseCallback = {}
        onClose()
    }

    func handleAppear(modal: LoomModalController) {
        if let view = modal.screen.loomView {
            attachLoomView(view)
        }
        if let window = modal.window {
            installWindowHandlers(on: window)
            updateModalSize(for: window, animated: false)
        }
    }

    private func installWindowHandlers(on window: Window) {
        guard registeredWindow !== window else { return }
        removeWindowHandlers()
        registeredWindow = window

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.elementsHidden else { return .rejected }
            self.loomView?.handle("rotate")
            return .invoked
        }, with: keyHandlerToken, for: .R, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.elementsHidden else { return .rejected }
            self.loomView?.handle("draw")
            return .invoked
        }, with: keyHandlerToken, for: .D, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.elementsHidden else { return .rejected }
            self.loomView?.handle("deleteImage")
            return .invoked
        }, with: keyHandlerToken, for: .Delete, priority: .modal)

        window.set(handler: { [weak self] event -> KeyHandlerResult in
            guard let self, !self.elementsHidden, !event.modifierFlags.contains(.shift) else { return .rejected }
            self.loomView?.handle("undo")
            return .invoked
        }, with: keyHandlerToken, for: .Z, priority: .modal, modifierFlags: [.command])

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let self, !self.elementsHidden else { return .rejected }
            self.loomView?.handle("redo")
            return .invoked
        }, with: keyHandlerToken, for: .Z, priority: .modal, modifierFlags: [.command, .shift])

        previousCopyHandler = window.copyhandler
        previousPasteHandler = window.pastehandler

        window.pastehandler = { [weak self] in
            guard let self else { return false }
            if self.elementsHidden {
                return self.previousPasteHandler?() ?? false
            }
            self.loomView?.handle("pasteImage")
            return true
        }
        window.copyhandler = { [weak self] in
            guard let self else { return }
            if self.elementsHidden {
                self.previousCopyHandler?()
                return
            }
            self.loomView?.handle("copy")
        }

        if fixedModalSize == nil {
            resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self, weak window] _ in
                guard let self, let window else { return }
                self.updateModalSize(for: window, animated: false)
            }
        }
    }

    private func removeWindowHandlers() {
        if let observer = resizeObserver {
            NotificationCenter.default.removeObserver(observer)
            resizeObserver = nil
        }
        guard let window = registeredWindow else { return }
        window.removeAllHandlers(for: keyHandlerToken)
        window.pastehandler = previousPasteHandler
        window.copyhandler = previousCopyHandler
        previousPasteHandler = nil
        previousCopyHandler = nil
        registeredWindow = nil
    }

    private func updateModalSize(for window: Window, animated: Bool) {
        guard fixedModalSize == nil, let contentSize = window.contentView?.frame.size, contentSize.width > 0, contentSize.height > 0 else { return }
        let target = Self.modalSize(contentSize: contentSize)
        hostModal?.modal?.resize(with: target, animated: animated)
    }

    static func modalSize(contentSize: NSSize) -> NSSize {
        NSMakeSize(contentSize.width - 80, contentSize.height - 160)
    }

    static func initialModalSize(for context: any AccountContextProtocol) -> NSSize {
        if let contentSize = context.window.contentView?.frame.size, contentSize.width > 0, contentSize.height > 0 {
            return modalSize(contentSize: contentSize)
        }
        return NSMakeSize(760, 560)
    }
}

struct EditImageScreen {
    let libraries: LoomLibraries
    let media: LoomNativeControlFactory
    let images: LoomImageSource
    let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    let meta: [String: Value]
    let onResult: (Value) -> Void
    let onClose: () -> Void
}

enum EditImageLoomLibrary {
    static func load(
        _ path: URL,
        context: any AccountContextProtocol,
        defaultData: EditedImageData? = nil,
        settings: EditControllerSettings = .plain,
        doneString: String? = nil,
        confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)? = nil,
        canCutOut: Bool = false,
        allowsAnimation: Bool = false,
        analyticsContext: AnalyticsContext? = nil,
        onResult: @escaping (URL, EditedImageData?) -> Void = { _, _ in },
        onCancelled: (() -> Void)? = nil,
        onClose: @escaping () -> Void = {},
        completion: @escaping (ModalViewController?) -> Void
    ) {
        ImageDecodeClient.synchronousQueue.async {
            let image = isolatedEditorImage(contentsOf: path)
            DispatchQueue.main.async {
                guard let image else {
                    completion(nil)
                    return
                }
                completion(EditImageModalController(
                    path,
                    context: context,
                    defaultData: defaultData,
                    settings: settings,
                    doneString: doneString,
                    confirm: confirm,
                    canCutOut: canCutOut,
                    allowsAnimation: allowsAnimation,
                    decodedImage: image,
                    analyticsContext: analyticsContext,
                    onResult: onResult,
                    onCancelled: onCancelled,
                    onClose: onClose
                ))
            }
        }
    }

    static func make(
        path: URL,
        context: any AccountContextProtocol,
        defaultData: EditedImageData?,
        settings: EditControllerSettings,
        doneString: String?,
        confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?,
        canCutOut: Bool,
        allowsAnimation: Bool,
        decodedImage: CGImage,
        analyticsContext: AnalyticsContext?,
        modalSize: NSSize? = nil,
        onResult: @escaping (URL, EditedImageData?) -> Void,
        onCancelled: (() -> Void)?,
        onClose: @escaping () -> Void
    ) -> EditImageScreen {
        let size = modalSize ?? EditImageSession.initialModalSize(for: context)
        let session = EditImageSession(
            path: path,
            context: context,
            defaultData: defaultData,
            settings: settings,
            doneString: doneString,
            confirm: confirm,
            canCutOut: canCutOut,
            allowsAnimation: allowsAnimation,
            decodedImage: decodedImage,
            analyticsContext: analyticsContext,
            fixedModalSize: modalSize,
            onResult: onResult,
            onCancelled: onCancelled,
            onClose: onClose
        )

        let libraries = LoomLibraries([LoomTelegramLibraries.editImage])
        libraries.implementSource("editImage.state") { _, call, update in
            if let view = call.origin as? LoomView {
                session.attachLoomView(view)
            }
            return session.subscribeState(update)
        }
        libraries.implementAction("editImage.rotate") { _, _ in
            session.rotate()
        }
        libraries.implementAction("editImage.flip") { _, _ in
            session.flip()
        }
        libraries.implementAction("editImage.setDimensions") { args, _ in
            session.setDimensions(args.first?.asString ?? "none")
        }
        libraries.implementAction("editImage.openDraw") { _, _ in
            session.openDraw()
        }
        libraries.implementAction("editImage.openCutout") { args, call in
            session.openCutout(event: args.first?.asString ?? "cutoutApplied", call: call)
        }
        libraries.implementAction("editImage.reset") { _, _ in
            session.reset()
        }
        libraries.implementAction("editImage.save") { args, call in
            session.save(event: args.first?.asString ?? "saveResult", call: call)
        }
        libraries.implementAction("editImage.cancel") { _, _ in
            session.cancel()
        }
        libraries.implementAction("editImage.deleteSelectedImage") { _, _ in
            session.deleteSelectedImage()
        }
        libraries.implementAction("editImage.undo") { _, _ in
            session.undo()
        }
        libraries.implementAction("editImage.redo") { _, _ in
            session.redo()
        }
        libraries.implementAction("editImage.copy") { _, _ in
            session.copySomething()
        }
        libraries.implementAction("editImage.paste") { _, _ in
            session.triggerPaste()
        }

        let media: LoomNativeControlFactory = { element, _ in
            if element.style.image == "editImage.canvas" {
                return EditImageCanvasControl(session: session)
            }
            return nil
        }

        let images = EditImageImageSource(fallback: (context as? LoomUIContextProviding)?.loomImages)

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, modalFrameSize in
            let controller = LoomModalController(screen, modalInteractions: interactions, size: modalFrameSize)
            if let analyticsContext {
                screen.analyticsContext = analyticsContext
                controller.analyticsContext = analyticsContext
            }
            controller.onAppear = { [weak session] modal in
                session?.handleAppear(modal: modal)
            }
            session.attach(modal: controller, screen: screen)
            return controller
        }

        return EditImageScreen(
            libraries: libraries,
            media: media,
            images: images,
            modal: modal,
            meta: [
                "width": .double(Double(size.width)),
                "height": .double(Double(size.height)),
            ],
            onResult: { value in
                session.handleResult(value)
            },
            onClose: {
                session.handleClose()
            }
        )
    }
}
