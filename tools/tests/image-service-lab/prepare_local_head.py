import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path


REVISION = "30547037db95d5b069d75793957cd1807e11a0c6"
ROOT = Path(__file__).resolve().parents[3]
DRAWING = "packages/TGUIKit/Sources/DrawingContext.swift"
IMAGE = "packages/TGUIKit/Sources/Image.swift"
EXTENSIONS = "packages/TGUIKit/Sources/Extensions.swift"
MEDIA = "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/MediaUtils.swift"
AVATAR = "packages/TelegramUtils/Sources/TelegramUtils/PeerAvatarImage.swift"
TRANSFORM = "packages/TGUIKit/Sources/TransformImageView.swift"
APP = "Telegram-Mac/app/AppDelegate.swift"
AVATAR_LAYER = "packages/AvatarUI/Sources/AvatarUI/AvatarLayer.swift"


def git(*arguments):
    return subprocess.check_output(["git", "-C", str(ROOT), *arguments])


def prepare(output, generated):
    current = git("rev-parse", "HEAD").decode().strip()
    if subprocess.run(["git", "-C", str(ROOT), "merge-base", "--is-ancestor", REVISION, current]).returncode != 0:
        raise SystemExit(f"local-head is pinned to {REVISION}, which is not an ancestor of current HEAD {current}")
    output.mkdir(parents=True, exist_ok=True)
    sources = {}
    provenance = {}
    for path in (DRAWING, IMAGE, EXTENSIONS, MEDIA, AVATAR, TRANSFORM, APP, AVATAR_LAYER):
        data = git("show", f"{REVISION}:{path}")
        snapshot = output / "sources" / path
        snapshot.parent.mkdir(parents=True, exist_ok=True)
        snapshot.write_bytes(data)
        sources[path] = data.decode()
        provenance[path] = {"sha256": hashlib.sha256(data).hexdigest(), "slices": []}

    def lines(path, first, last):
        text = "\n".join(sources[path].splitlines()[first - 1:last]) + "\n"
        provenance[path]["slices"].append({"first": first, "last": last, "sha256": hashlib.sha256(text.encode()).hexdigest()})
        return text

    def between(path, first, following):
        text = sources[path]
        start = text.index(first)
        stop = text.index(following, start)
        return lines(path, text[:start].count("\n") + 1, text[:stop].count("\n"))

    drawing = between(DRAWING, "public let deviceColorSpace:", "public func generateImagePixel(")
    settings = between(DRAWING, "public func getSharedDevideGraphicsContextSettings(", "public class DrawingContext")
    context = between(DRAWING, "public class DrawingContext", "    public func colorAt(") + "}\n"
    parsing = between(DRAWING, "public enum ParsingError:", "public func drawSvgPath(")
    svg = sources[DRAWING][sources[DRAWING].index("public func convertSvgPath("):]
    provenance[DRAWING]["slices"].append({"first": 620, "last": len(sources[DRAWING].splitlines()), "sha256": hashlib.sha256(svg.encode()).hexdigest()})
    avatar_bubble = between(IMAGE, "public func addAvatarBubblePath(", "public func downsampledImage(")
    avatar = sources[IMAGE][sources[IMAGE].index("public func roundImage("):]
    provenance[IMAGE]["slices"].append({"first": 85, "last": len(sources[IMAGE].splitlines()), "sha256": hashlib.sha256(avatar.encode()).hexdigest()})
    geometry = "extension CGSize {\n" + lines(EXTENSIONS, 1126, 1129) + lines(EXTENSIONS, 1135, 1138) + lines(EXTENSIONS, 1154, 1156) + "}\n"
    geometry += "extension CGRect {\n" + lines(EXTENSIONS, 1393, 1402) + "}\n"
    geometry += "extension CGImage {\n" + lines(EXTENSIONS, 1465, 1467) + lines(EXTENSIONS, 1473, 1475) + "}\n"
    decode = lines(MEDIA, 601, 607)
    source = "import AppKit\nimport Accelerate\nimport ImageIO\nimport SwiftSignalKit\n\n"
    source += "private enum System { static var backingScale: CGFloat = 1 }\n"
    source += drawing + settings + context + parsing + svg + avatar_bubble + avatar + geometry
    source += '''
enum LocalHeadReference {
    static let revision = "''' + REVISION + '''"
    private static let thumbnailWorkers = ThreadPool(threadCount: 2, threadPriority: 0.3)
    private static let avatarWorkers = ThreadPool(threadCount: 5, threadPriority: 1)
    private static var screenProfile: CGColorSpace?

    static func configure(screenColorSpace: CGColorSpace?, backingScale: CGFloat) {
        precondition(Thread.isMainThread)
        System.backingScale = backingScale
        screenProfile = screenColorSpace
        setDisplayColorSpace(screenColorSpace)
        let name = screenColorSpace?.name as String? ?? "unavailable"
        print("LOCALHEADCONFIG displayProfileAvailable=\\(screenColorSpace == nil ? "no" : "yes") displayColorSpace=\\(name) conversionConfigured=\\(displayColorConversion.with { $0 != nil } ? "yes" : "no")")
    }

    static func decodeThumbnail(_ action: @escaping () -> Void) {
        thumbnailWorkers.nextQueue().addTask(ThreadPoolTask { _ in action() })
    }

    static func decodeAvatar(_ action: @escaping () -> Void) {
        avatarWorkers.nextQueue().addTask(ThreadPoolTask { _ in action() })
    }

    static func thumbnail(data: Data, width: Int, height: Int) -> CGImage? {
        precondition(width > 0 && height > 0)
        let size = CGSize(width: width, height: height)
        let context = DrawingContext(size: size, scale: 1, clear: true)
        let fittedSize = size
        let fittedRect = CGRect(origin: .zero, size: fittedSize)
        let fullSizeData = data
        var fullSizeImage: CGImage?
''' + decode + '''
        }
        guard let fullSizeImage else { return nil }
        context.withContext { c in
            c.setBlendMode(.copy)
            c.interpolationQuality = .low
            c.draw(fullSizeImage, in: fittedRect)
        }
        return context.generateDisplayImage()
    }

    static func avatar(data: Data, side: Int) -> CGImage? {
        precondition(side > 0)
        return roundImage(data, CGSize(width: side, height: side), scale: 1).map(makeDisplayImage)
    }

    static func expectedColorSpace() -> CGColorSpace {
        displayColorConversion.with { $0?.colorSpace } ?? DeviceGraphicsContextSettings.shared.colorSpace
    }

    static func expectedBytesPerRow(width: Int) -> Int {
        DeviceGraphicsContextSettings.shared.bytesPerRow(forWidth: width)
    }

    static func expectedBitmapInfo() -> CGBitmapInfo {
        DeviceGraphicsContextSettings.shared.opaqueBitmapInfo
    }

    static func validateOutput(_ image: CGImage, avatar: Bool, report: Bool) {
        let settings = DeviceGraphicsContextSettings.shared
        let target = expectedColorSpace()
        guard let actual = image.colorSpace else { preconditionFailure("local-head output has no color space") }
        let configuredConversion = displayColorConversion.with { $0 != nil }
        let converted = configuredConversion && CFEqual(actual, target)
        precondition(converted || CFEqual(actual, settings.colorSpace), "local-head output uses neither the HEAD source nor display profile")
        precondition(image.bitsPerComponent == settings.bitsPerComponent && image.bitsPerPixel == settings.bitsPerPixel)
        precondition(image.bitmapInfo == settings.opaqueBitmapInfo)
        precondition(image.bytesPerRow == settings.bytesPerRow(forWidth: image.width))
        precondition(image.shouldInterpolate)
        if report {
            let original = settings.colorSpace.name as String? ?? "unnamed"
            let final = actual.name as String? ?? "unnamed"
            let display = screenProfile?.name as String? ?? "unavailable"
            let matchesDisplay = screenProfile.map { CFEqual(actual, $0) ? "yes" : "no" } ?? "unavailable"
            let conversion = converted ? (avatar ? "vImage-copy" : "vImage-in-place") : "none"
            print("IMAGEFORMAT local-head kind=\\(avatar ? "avatar" : "thumbnail") preconversionColorSpace=\\(original) colorSpace=\\(final) displayColorSpace=\\(display) matchesDisplay=\\(matchesDisplay) bitsPerComponent=\\(image.bitsPerComponent) bitsPerPixel=\\(image.bitsPerPixel) bitmapInfo=\\(image.bitmapInfo.rawValue) width=\\(image.width) height=\\(image.height) rowBytes=\\(image.bytesPerRow) rowAlignment=32 conversion=\\(conversion) caCommit=implicit")
        }
    }
}
'''
    source = re.sub(r"/\*.*?\*/", "", source, flags=re.DOTALL)
    source = re.sub(r"//[^\n]*", "", source)
    source = "\n".join(line.rstrip() for line in source.splitlines()) + "\n"
    source = re.sub(r"\n{3,}", "\n\n", source)
    generated.parent.mkdir(parents=True, exist_ok=True)
    generated.write_text(source)
    (output / "LocalHead.generated.swift").write_text(source)
    signal_path = "submodules/telegram-ios/submodules/SSignalKit/SwiftSignalKit2/Source"
    signal_revision = git("ls-tree", REVISION, "submodules/telegram-ios").decode().split()[2]
    signal_sources = {}
    for name in ("Atomic.swift", "ThreadPool.swift", "Queue.swift", "Signal_Dispatch.swift"):
        relative = f"submodules/SSignalKit/SwiftSignalKit2/Source/{name}"
        expected = subprocess.check_output(["git", "-C", str(ROOT / "submodules/telegram-ios"), "show", f"{signal_revision}:{relative}"])
        actual = (ROOT / signal_path / name).read_bytes()
        if actual != expected:
            raise SystemExit(f"local-head requires unchanged HEAD SwiftSignalKit source: {name}")
        snapshot = output / "sources" / signal_path / name
        snapshot.parent.mkdir(parents=True, exist_ok=True)
        snapshot.write_bytes(expected)
        signal_sources[name] = hashlib.sha256(expected).hexdigest()
    manifest = {
        "revision": REVISION,
        "candidate_revision": current,
        "generated_sha256": hashlib.sha256(source.encode()).hexdigest(),
        "sources": provenance,
        "swift_signal_kit_revision": signal_revision,
        "swift_signal_kit_sources": signal_sources,
        "workload": "Complete upright JPEG, aspect-matched 320-pixel chat photos with no corners, no inset, no thumbnail placeholder; normal circular 64-pixel peer avatars; scale 1 because fixture dimensions are pixels.",
        "thumbnail_path": "chatMessagePhoto complete branch -> DrawingContext.generateDisplayImage -> main queue -> layer.contents",
        "avatar_path": "roundImage -> makeDisplayImage -> main queue -> layer.contents",
        "display_profile": "window.screen ?? NSScreen.main, matching HEAD AppDelegate.updateDisplayColorSpace",
        "bitmap": "DeviceGraphicsContextSettings default DeviceRGB/premultiplied BGRA/32-byte rows; HEAD vImage display conversion",
        "core_animation": "Disabled layer actions; implicit run-loop commit; no explicit CATransaction commit or flush",
        "adapter": "HEAD drawing/color/roundImage/parser/geometry methods copied unchanged except removed comments; completed chat photo branch specialized to the fixed workload. System.backingScale supplied by host; scale-dependent non-square/forum/bubble branches are excluded.",
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    print(f"LOCALHEAD revision={REVISION} generatedSHA256={manifest['generated_sha256']} manifest={output / 'manifest.json'}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--generated", type=Path, default=ROOT / "tools/tests/image-service-lab/pkg/Sources/Host/LocalHead.generated.swift")
    options = parser.parse_args()
    prepare(options.output, options.generated)
