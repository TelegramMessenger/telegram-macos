import argparse
import json
import subprocess
from pathlib import Path

from prepare_local_head import EXTENSIONS, MEDIA, REVISION, ROOT, git, prepare


def run(output, fixtures, products):
    output.mkdir(parents=True, exist_ok=True)
    generated = output / "LocalHead.generated.swift"
    prepare(output / "reference", generated)
    media = git("show", f"{REVISION}:{MEDIA}").decode().splitlines()
    extensions = git("show", f"{REVISION}:{EXTENSIONS}").decode().splitlines()
    support = '''
import CryptoKit

private struct ReferenceRenderData {
    let fullSizeData: Data?
    let thumbnailData: Data? = nil
    let fullSizeComplete = true
}
private enum ReferenceResizeMode {
    case none, blurBackground, fill(NSColor), fillTransparent, imageColor
}
private struct ReferenceArguments {
    let imageSize: CGSize
    var drawingSize: CGSize { imageSize }
    var boundingSize: CGSize { imageSize }
    var drawingRect: CGRect { CGRect(origin: .zero, size: imageSize) }
    let resizeMode = ReferenceResizeMode.none
}
private struct ReferenceColors {
    let background = NSColor.black
    let transparentBackground = NSColor.clear
}
private struct ReferenceTheme { let colors = ReferenceColors() }
private let theme = ReferenceTheme()
private func telegramFastBlur(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded placeholder branch") }
private func telegramFastBlurMore(_ width: Int32, _ height: Int32, _ row: Int32, _ bytes: UnsafeMutableRawPointer) { preconditionFailure("fixture entered excluded placeholder branch") }
private func addCorners(_ context: DrawingContext, arguments: ReferenceArguments, scale: CGFloat) {}
private func floorToScreenPixels(_ scale: CGFloat, _ value: CGFloat) -> CGFloat { floor(value * scale) / scale }
extension CGSize {
''' + "\n".join(extensions[1080:1091]) + '''
}
extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}
private func referenceThumbnail(_ bytes: Data, width: Int, height: Int) -> CGImage? {
    let data = ReferenceRenderData(fullSizeData: bytes)
    let arguments = ReferenceArguments(imageSize: CGSize(width: width, height: height))
    let scale: CGFloat = 1
    let render: () -> DrawingContext = {
''' + "\n".join(media[582:749]) + '''
    }
    return render().generateDisplayImage()
}
private func pixels(_ image: CGImage) -> Data {
    let bytes = image.dataProvider!.data! as Data
    var result = Data()
    for row in 0 ..< image.height {
        result.append(bytes[(row * image.bytesPerRow) ..< (row * image.bytesPerRow + image.width * 4)])
    }
    return result
}
private func compare(_ actual: CGImage?, _ expected: CGImage?, name: String, profile: String) -> [String: Any] {
    guard let actual, let expected else { preconditionFailure("nil parity output: \\(name)") }
    precondition(actual.width == expected.width && actual.height == expected.height)
    precondition(actual.bytesPerRow == expected.bytesPerRow)
    precondition(actual.bitsPerComponent == expected.bitsPerComponent && actual.bitsPerPixel == expected.bitsPerPixel)
    precondition(actual.bitmapInfo == expected.bitmapInfo)
    precondition(actual.shouldInterpolate == expected.shouldInterpolate)
    precondition(CFEqual(actual.colorSpace!, expected.colorSpace!))
    let actualPixels = pixels(actual)
    precondition(actualPixels == pixels(expected), "pixel mismatch: \\(name) profile=\\(profile)")
    LocalHeadReference.validateOutput(actual, avatar: name.hasPrefix("av64_"), report: false)
    return ["fixture": name, "profile": profile, "pixelSHA256": SHA256.hash(data: actualPixels).map { String(format: "%02x", $0) }.joined(), "rowBytes": actual.bytesPerRow, "bitmapInfo": actual.bitmapInfo.rawValue]
}
let fixtureRoot = URL(fileURLWithPath: CommandLine.arguments[1])
let names = try FileManager.default.contentsOfDirectory(atPath: fixtureRoot.path).filter { $0.hasPrefix("th320_") || $0.hasPrefix("av64_") }.sorted()
precondition(!names.isEmpty)
var results: [[String: Any]] = []
for (profileName, profile) in [("DeviceRGB", nil), ("sRGB", CGColorSpace(name: CGColorSpace.sRGB)), ("DisplayP3", CGColorSpace(name: CGColorSpace.displayP3))] {
    LocalHeadReference.configure(screenColorSpace: profile, backingScale: 2)
    for name in names {
        let bytes = try Data(contentsOf: fixtureRoot.appendingPathComponent(name))
        if name.hasPrefix("th320_") {
            let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            let width = properties[kCGImagePropertyPixelWidth] as! Int
            let height = properties[kCGImagePropertyPixelHeight] as! Int
            results.append(compare(LocalHeadReference.thumbnail(data: bytes, width: width, height: height), referenceThumbnail(bytes, width: width, height: height), name: name, profile: profileName))
        } else {
            var image = roundImage(bytes, CGSize(width: 64, height: 64), cornerRadius: -1, scale: 1, bubble: false)
            image = image.flatMap(makeDisplayImage)
            results.append(compare(LocalHeadReference.avatar(data: bytes, side: 64), image, name: name, profile: profileName))
        }
    }
}
let output = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("LOCALHEAD_PARITY PASS images=\\(results.count) profiles=3 pixelSHA256/layout/profile/interpolation=identical")
'''
    source = output / "main.swift"
    source.write_text(generated.read_text() + support)
    executable = output / "parity"
    command = ["xcrun", "swiftc", "-O", "-module-cache-path", str(output / "clang"), "-I", str(products), str(source), str(products / "SwiftSignalKit.o"), "-o", str(executable)]
    subprocess.run(command, check=True)
    subprocess.run([str(executable), str(fixtures), str(output / "pixel-parity.json")], check=True)
    data = json.loads((output / "pixel-parity.json").read_text())
    print(f"Verified {len(data)} outputs against the unspecialized HEAD chat-photo closure and HEAD avatar pipeline; {output / 'pixel-parity.json'}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("fixtures", type=Path)
    parser.add_argument("products", type=Path)
    arguments = parser.parse_args()
    run(arguments.output, arguments.fixtures, arguments.products)
