import Colors
import ImageDecodeXPC
import Foundation
import InputDataUI
import LoomCore; import LoomUI
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import LottiePlayer

final class QrStudioExportSticker {
    let frames: [LoomPixelImage]
    let period: Double

    init(frames: [LoomPixelImage], period: Double) {
        self.frames = frames
        self.period = period
    }

    func image(group: Int, at time: Double, motion: LoomMotionPlan) -> LoomPixelImage? {
        guard !self.frames.isEmpty else { return nil }
        let plan = motion("frames", .int(self.frames.count), .double(self.period), .int(group), .int(qrStudioPhaseGroupCount), .double(0), .double(time), .bool(true), .bool(false))
        return plan["frame"]?.asInt.flatMap { self.frames.indices.contains($0) ? self.frames[$0] : nil }
    }
}

private let qrStudioExportMaxFrames = 600
private let qrStudioExportRenderTimeout: TimeInterval = 10.0
private let qrStudioExportDecodeQueue = Queue(name: "org.telegram.QrStudioExportDecode", qos: .userInitiated)
private let qrStudioPreviewDecodeQueue = Queue(name: "org.telegram.QrStudioPreviewDecode", qos: .userInteractive)

func qrStudioDecodeExportPlane(pixelSide: Int, firstFrameOnly: Bool = false) -> QrStudioExportSticker? {
    assert(!Thread.isMainThread)
    guard pixelSide > 0, let data = LoomAssets.data("PlaneLogoPlain") else { return nil }
    let animation = LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .bundle("qr_studio_plane"), size: CGSize(width: CGFloat(pixelSide), height: CGFloat(pixelSide)), backingScale: 1), type: .lottie, cachePurpose: .none)
    guard let renderer = animation.initialize() else { return nil }
    let frameCount = Int(renderer.endFrame - renderer.startFrame)
    guard frameCount > 0 else { return nil }
    let frameRate = max(1, renderer.mainFps)
    let step = QrStudioExportMotion.frameStep(frameDuration: 1.0 / Double(frameRate))
    var frames: [LoomPixelImage] = []
    for index in stride(from: 0, to: firstFrameOnly ? 1 : frameCount, by: step) {
        guard let image = renderer.renderWaiting(at: renderer.startFrame + Int32(index), timeout: qrStudioExportRenderTimeout)?.image, let tinted = qrStudioTinted(image, color: .white) else {
            return nil
        }
        frames.append(tinted)
    }
    return frames.isEmpty ? nil : QrStudioExportSticker(frames: frames, period: Double(frameCount) / Double(frameRate))
}

func qrStudioDecodeExportPlaneSignal(pixelSide: Int) -> Signal<LoomPixelImage?, NoError> {
    Signal { subscriber in
        subscriber.putNext(qrStudioDecodeExportPlane(pixelSide: pixelSide, firstFrameOnly: true)?.frames.first)
        subscriber.putCompletion()
        return EmptyDisposable
    } |> runOn(qrStudioExportDecodeQueue)
}

private func qrStudioExportFrame(_ image: LoomPixelImage, side: Int, tint: PlatformColor?) -> LoomPixelImage? {
    var result = image
    if image.width != side || image.height != side {
        guard image.width > 0, image.height > 0 else { return nil }
        var drawing = qrStudioDrawing(width: side, height: side)
        let scale = min(CGFloat(side) / CGFloat(image.width), CGFloat(side) / CGFloat(image.height))
        let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
        drawing.draw(image, in: CGRect(x: (CGFloat(side) - width) * 0.5, y: (CGFloat(side) - height) * 0.5, width: width, height: height), quality: .high)
        guard let squared = drawing.image() else { return nil }
        result = squared
    }
    return tint.map { qrStudioTinted(result, color: $0) } ?? result
}

private func qrStudioExportFrames(file: TelegramMediaFile, path: String, pixelSide: Int, tint: PlatformColor?, firstFrameOnly: Bool) -> QrStudioExportSticker? {
    assert(!Thread.isMainThread)
    let type: LottieAnimationType
    let data: Data
    var renderSize = CGSize(width: CGFloat(pixelSide), height: CGFloat(pixelSide))
    if file.mimeType == "video/webm" {
        guard let value = path.data(using: .utf8) else { return nil }
        type = .webm
        data = value
        if let dimensions = file.dimensions, dimensions.width > 0, dimensions.height > 0 {
            let scale = CGFloat(pixelSide) / CGFloat(max(dimensions.width, dimensions.height))
            renderSize = CGSize(width: max(1.0, (CGFloat(dimensions.width) * scale).rounded()), height: max(1.0, (CGFloat(dimensions.height) * scale).rounded()))
        }
    } else if file.mimeType != "image/webp", file.mimeType.hasPrefix("image/") {
        guard let bytes = MediaBoxContent.read(path: path), let source = remoteImageSourceCreateWithData(bytes), let image = remoteImageSourceCreateImageAtIndex(source, 0, nil), let frame = qrStudioExportFrame(image, side: pixelSide, tint: tint) else {
            return nil
        }
        return QrStudioExportSticker(frames: [frame], period: 0.0)
    } else {
        guard let value = MediaBoxContent.read(path: path) else { return nil }
        type = file.mimeType == "image/webp" ? .webp : .lottie
        data = value
    }

    let animation = LottieAnimation(compressed: data, key: LottieAnimationEntryKey(key: .media(file.fileId), size: renderSize, backingScale: 1), type: type, cachePurpose: .none)
    guard let renderer = animation.initialize() else { return nil }
    let start = renderer.startFrame
    let total = type == .webm ? qrStudioExportMaxFrames : max(1, Int(renderer.endFrame - renderer.startFrame))
    let fixedDuration: Double? = switch type {
    case .lottie: 1.0 / Double(renderer.mainFps > 0 ? renderer.mainFps : 60)
    case .webm: 1.0 / Double(renderer.fps > 0 ? renderer.fps : 30)
    case .webp: nil
    }
    let limit = firstFrameOnly ? 1 : min(total, qrStudioExportMaxFrames)
    var frames: [LoomPixelImage] = []
    var period = 0.0
    var step = 1
    for index in 0 ..< limit {
        if index % step != 0, type == .lottie, let fixedDuration {
            period += fixedDuration
            continue
        }
        guard let rendered = renderer.renderWaiting(at: start + Int32(index), timeout: qrStudioExportRenderTimeout) else {
            if type == .webm && renderer.hasTerminalFailure { return nil }
            break
        }
        let duration = fixedDuration ?? rendered.duration
        if index == 0 { step = QrStudioExportMotion.frameStep(frameDuration: duration) }
        period += duration
        if index % step == 0, let image = rendered.image, let frame = qrStudioExportFrame(image, side: pixelSide, tint: tint) {
            frames.append(frame)
        }
    }
    return frames.isEmpty ? nil : QrStudioExportSticker(frames: frames, period: frames.count > 1 ? period : 0.0)
}

private func qrStudioStickerResourcePath(_ engine: TelegramEngine, _ file: TelegramMediaFile) -> Signal<String?, NoError> {
    let box = engine.account.postbox.mediaBox
    let reference = FileMediaReference.standalone(media: file).resourceReference(file.resource)
    return Signal { subscriber in
        let work = DisposableSet()
        work.add(fetchedMediaResource(mediaBox: box, userLocation: .other, userContentType: .sticker, reference: reference).start())
        work.add((box.resourceData(file.resource) |> filter(\.complete) |> take(1)).start(next: {
            subscriber.putNext($0.storagePath)
            subscriber.putCompletion()
        }))
        return work
    }
}

func qrStudioDecodeExportSticker(context: any AccountContextProtocol, file: TelegramMediaFile, pixelSide: Int, tint: PlatformColor?, firstFrameOnly: Bool) -> Signal<QrStudioExportSticker?, NoError> {
    guard pixelSide > 0 else { return .single(nil) }
    let paint: PlatformColor? = tint ?? (file.isCustomTemplateEmoji ? .white : nil)
    let queue = firstFrameOnly ? qrStudioPreviewDecodeQueue : qrStudioExportDecodeQueue
    return qrStudioStickerResourcePath(context.engine, file)
        |> timeout(10.0, queue: queue, alternate: .single(nil))
        |> deliverOn(queue)
        |> map { $0.flatMap { qrStudioExportFrames(file: file, path: $0, pixelSide: pixelSide, tint: paint, firstFrameOnly: firstFrameOnly) } }
}
