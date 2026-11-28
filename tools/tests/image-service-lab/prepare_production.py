import argparse
import hashlib
import json
import re
from pathlib import Path

from prepare_local_head import ROOT, DRAWING, IMAGE, EXTENSIONS, MEDIA, AVATAR, TRANSFORM

REMOTE = "packages/ImageDecodeXPC/Sources/ImageDecodeXPC/RemoteImageSource.swift"


def prepare(output, generated):
    output.mkdir(parents=True, exist_ok=True)
    paths = (DRAWING, IMAGE, EXTENSIONS, MEDIA, AVATAR, TRANSFORM, REMOTE, "tools/tests/image-service-lab/prepare_production.py", "tools/tests/image-service-lab/pkg/Sources/Host/main.swift")
    sources = {path: (ROOT / path).read_text() for path in paths}
    provenance = {}
    for path, source in sources.items():
        snapshot = output / "sources" / path
        snapshot.parent.mkdir(parents=True, exist_ok=True)
        snapshot.write_text(source)
        provenance[path] = hashlib.sha256(source.encode()).hexdigest()

    def between(path, start, end):
        text = sources[path]
        offset = text.index(start)
        return text[offset:text.index(end, offset)]

    def member(path, start):
        text = sources[path]
        offset = text.index(start)
        opening = text.index("{", offset)
        depth = 1
        end = opening + 1
        while depth:
            depth += (text[end] == "{") - (text[end] == "}")
            end += 1
        return text[offset:end] + "\n"

    source = "import AppKit\nimport CoreMedia\nimport Accelerate\nimport ImageIO\nimport SwiftSignalKit\nimport ImageDecodeXPC\n\n"
    source += "private enum System { static var backingScale: CGFloat = 1 }\n"
    source += between(DRAWING, "public final class ImageDataTransformation", "public func generateImage(")
    source += between(DRAWING, "public let deviceColorSpace:", "public func generateImagePixel(")
    source += between(DRAWING, "public func getSharedDevideGraphicsContextSettings(", "    public func colorAt(") + "}\n"
    source += between(DRAWING, "public enum ParsingError:", "public func drawSvgPath(")
    source += sources[DRAWING][sources[DRAWING].index("public func convertSvgPath("):]
    source += between(IMAGE, "public func addAvatarBubblePath(", "public func downsampledImage(")
    source += member(IMAGE, "public func roundImage(")
    source += member(TRANSFORM, "private final class ImageRenderState")
    source += member(EXTENSIONS, "public final class TransformImageResult")
    source += "extension CGSize {\n"
    for signature in ("    func fitted(_ size: CGSize)", "    func aspectFilled(_ size: CGSize)", "    func aspectFitted(_ size: CGSize)", "    var bounds: CGRect"):
        source += member(EXTENSIONS, signature)
    source += "}\nextension CGRect {\n"
    extension = sources[EXTENSIONS][sources[EXTENSIONS].index("extension CGRect"):]
    original = sources[EXTENSIONS]
    sources[EXTENSIONS] = extension
    source += member(EXTENSIONS, "    func focus(_ size:NSSize)")
    sources[EXTENSIONS] = original
    source += "}\nextension CGImage {\n"
    source += member(EXTENSIONS, "    var systemSize:NSSize")
    source += member(EXTENSIONS, "    var scale:CGFloat")
    source += "    var size: CGSize { CGSize(width: width, height: height) }\n}\n"
    source += between(REMOTE, "public final class RemoteImageSource", "public func isolatedImageData(").replace("client: ImageDecodeClient = .shared", "client: ImageDecodeClient = CurrentProductionAdapter.client")
    source += between(REMOTE, "public func remoteImageSourceCreateIncremental(", "public func remoteImageSourceCopyPropertiesAtIndex(")
    source += between(MEDIA, "private func prefetchMediaImages(", "public func chatMessagePhoto(").replace("client: ImageDecodeClient = .shared", "client: ImageDecodeClient = CurrentProductionAdapter.client")
    photo = between(MEDIA, "public func chatMessagePhoto(", "public func chatMessageWebFilePhoto(")
    transformation = photo[photo.index("        return ImageDataTransformation"):photo.rindex("    }\n}")]
    source += '''
public struct TransformImageArguments: Equatable {
    public static func == (lhs: TransformImageArguments, rhs: TransformImageArguments) -> Bool { lhs.imageSize == rhs.imageSize }
    let imageSize: CGSize
    var drawingSize: CGSize { imageSize }
    var boundingSize: CGSize { imageSize }
    var drawingRect: CGRect { CGRect(origin: .zero, size: imageSize) }
    fileprivate let resizeMode = ProductionResizeMode.none
}
private enum ProductionResizeMode { case none, blurBackground, fill(NSColor), fillTransparent, imageColor }
private struct ProductionColors { let background = NSColor.black; let transparentBackground = NSColor.clear }
private struct ProductionTheme { let colors = ProductionColors() }
private let theme = ProductionTheme()
private func telegramFastBlur(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded blur branch") }
private func telegramFastBlurMore(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded blur branch") }
private func addCorners(_ context: DrawingContext, arguments: TransformImageArguments, scale: CGFloat) {}
private func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat { floor(value * scale) / scale }
private func photo(_ data: ImageRenderData) -> ImageDataTransformation {
    let scale: CGFloat = 1
''' + transformation + "}\n"
    thumbnail_pool = re.search(r"private let threadPool = (ThreadPool\([^\n]+\))", sources[TRANSFORM]).group(1)
    avatar_pool = re.search(r"public let graphicsThreadPool = (ThreadPool\([^\n]+\))", sources[AVATAR]).group(1)
    source += '''
public enum CurrentProductionAdapter {
    static var client: ImageDecodeClient!
    private static let threadPool = ''' + thumbnail_pool + '''
    private static let graphicsThreadPool = ''' + avatar_pool + '''

    public static func configure(client: ImageDecodeClient, screenColorSpace: CGColorSpace?, backingScale: CGFloat) {
        precondition(Thread.isMainThread)
        self.client = client
        System.backingScale = backingScale
        setDisplayColorSpace(screenColorSpace)
    }

    public static func thumbnail(data: Data, width: Int, height: Int, completion: @escaping (CGImage?) -> Void) -> Disposable {
        let transformation = photo(ImageRenderData(nil, data, true))
        let arguments = TransformImageArguments(imageSize: CGSize(width: width, height: height))
        let signal = Signal<ImageDataTransformation, NoError>.single(transformation)
        let argumentsPromise = ValuePromise<TransformImageArguments>(ignoreRepeated: true)
        argumentsPromise.set(arguments)
        let alreadyRendered: TransformImageArguments? = nil
        let isProtected = false
        let synchronousLoad = false
__RENDER__
        let subscription = result.start(next: { completion($0?.image) })
        return ActionDisposable {
            renderState.cancel()
            subscription.dispose()
        }
    }

    public static func avatar(data: Data, side: Int, completion: @escaping (CGImage?) -> Void) -> Disposable {
        let prepared = Signal<Data, NoError> { subscriber in
            client.prefetchBatch([(data, ImageDecodeOptions(maxPixelSize: side, transform: false))]) {
                subscriber.putNext(data)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        return (prepared |> mapToSignal { value -> Signal<Data, NoError> in
            return .single(value) |> deliverOn(graphicsThreadPool)
        } |> map { data in
            roundImage(data, CGSize(width: side, height: side), scale: 1).map(makeDisplayImage)
        }).start(next: completion)
    }

    public static func validateOutput(_ image: CGImage) {
        let settings = DeviceGraphicsContextSettings.shared
        let expected = displayColorConversion.with { $0?.colorSpace } ?? settings.colorSpace
        precondition(image.colorSpace.map { CFEqual($0, expected) } == true)
        precondition(image.bitsPerComponent == settings.bitsPerComponent && image.bitsPerPixel == settings.bitsPerPixel)
        precondition(image.bitmapInfo == settings.opaqueBitmapInfo)
        precondition(image.bytesPerRow == settings.bytesPerRow(forWidth: image.width))
    }
}
'''
    renderer = between(TRANSFORM, "        let combine = combineLatest(signal, argumentsPromise.get())", "        let subscription = result.start(next:")
    renderer = renderer.replace("        self.renderState = renderState\n", "")
    renderer = renderer.replace("isProtected ? image?.cmSampleBuffer : nil", "nil")
    renderer = renderer.replace("} |> deliverOnImageDisplayQueue", "}")
    source = source.replace("__RENDER__", renderer)
    source = source.replace("        if let payloadKey = payloadKey { return client.isPayloadPoisoned(key: payloadKey) }\n", "")
    source = source.replace("    private var payloadKey: UInt64?\n", "")
    source = source.replace("        let payloadKey = self.payloadKey\n", "")
    source = source.replace("        var payloadKey = self.payloadKey\n", "")
    source = source.replace("        payloadKey = nil\n", "")
    source = source.replace("        self.payloadKey = payloadKey\n", "")
    source = source.replace("payloadKey.map { client.isPayloadPoisoned(key: $0) } == true", "client.isPayloadPoisoned(data)")
    source = source.replace("client.decodeSynchronouslyWithStatus(data, options: request, payloadKey: &payloadKey)", "client.decodeSynchronouslyWithStatus(data, options: request)")
    source = source.replace("RemoteImageSource", "ProductionRemoteImageSource").replace("remoteImageSource", "productionRemoteImageSource")
    source = re.sub(r"/\*.*?\*/", "", source, flags=re.DOTALL)
    source = re.sub(r"//[^\n]*", "", source)
    source = "\n".join(line.rstrip() for line in source.splitlines()) + "\n"
    source = re.sub(r"\n{3,}", "\n\n", source)
    fingerprint = hashlib.sha256(json.dumps(provenance, sort_keys=True).encode()).hexdigest()
    source += '\npublic extension CurrentProductionAdapter { static let sourceSHA256 = "' + fingerprint + '" }\n'
    generated.parent.mkdir(parents=True, exist_ok=True)
    generated.write_text(source)
    (output / "Production.generated.swift").write_text(source)
    manifest = dict(source_sha256=fingerprint, generated_sha256=hashlib.sha256(source.encode()).hexdigest(), sources=provenance, thumbnail_workers=thumbnail_pool, avatar_workers=avatar_pool, request_display_profile=False, thumbnail_path="current chatMessagePhoto prepare/execute -> current DrawingContext.generateDisplayImage", avatar_path="current avatar prefetch -> current roundImage -> current makeDisplayImage", specialization="complete upright aspect-matched JPEG; no placeholder/corners/insets; normal circular avatars; rendering pools and worker-to-main publication retained; one-shot RemoteImageSource injects the lab client through its public synchronous API")
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    return fingerprint


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--generated", type=Path, default=ROOT / "tools/tests/image-service-lab/pkg/Sources/ProductionAdapter/Production.generated.swift")
    args = parser.parse_args()
    print("PRODUCTION sourceSHA256=" + prepare(args.output, args.generated))
